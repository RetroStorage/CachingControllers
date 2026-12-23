/* See tcard.h. The register model comes from how the 2.0x firmware uses the chip. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tcard.h"

#define US(n)        ((uint64_t) (n) * (TCARD_HZ / 1000000))
#define T_DRIVE_CMD  US(200)
#define T_DRIVE_NEXT US(40)
#define T_ENGINE     US(60)
#define T_RESET      US(2000)

#define ST_BSY  0x80
#define ST_DRDY 0x40
#define ST_DSC  0x10
#define ST_DRQ  0x08
#define ST_ERR  0x01

static void
tlog(tcard_t *t, int level, const char *fmt, ...)
{
    char    line[300];
    va_list ap;

    if (!t->cfg.log || level > t->cfg.log_level)
        return;
    va_start(ap, fmt);
    vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    t->cfg.log(t->cfg.ctx, level, line);
}

static uint64_t
cur(const tcard_t *t)
{
    return t->running ? t->slice_end - (uint64_t) (int64_t) t->cpu.cycles : t->now;
}

static void
event_at(tcard_t *t, uint64_t *ev, uint64_t delay)
{
    uint64_t now = cur(t);

    *ev = now + delay;
    if (t->running && *ev < t->slice_end) {
        t->slice_end  = *ev;
        t->cpu.cycles = (int32_t) (*ev - now);
    }
}

/* ---- Interrupts: vector 10h + (1 = host, 2 = tick) ---------------------- */

static void
irq_raise(tcard_t *t, uint8_t src)
{
    t->pend |= src;
    t->cpu.irq_line = 1;
    t->sleep        = 0;
}

static int
intack(void *ctx)
{
    tcard_t *t = ctx;
    int      v = 0x10 + t->pend;

    t->pend         = 0;
    t->cpu.irq_line = 0;
    return v;
}

/* ---- Buffer memory ------------------------------------------------------ */

static uint8_t *
dram_at(tcard_t *t)
{
    static uint8_t junk[2];
    uint32_t       bank = t->page >> 14, p = t->page & 0x3fff;
    uint32_t       n    = bank == 0 ? t->cfg.dram_pages : bank == 1 ? t->cfg.dram_pages2 : 0;

    if (!n) {
        junk[0] = junk[1] = 0xff;
        return junk;
    }
    return t->dram + (((bank ? t->cfg.dram_pages : 0) + p % n) * 256u + (t->col & 255)) * 2;
}

static uint16_t
buf_get(tcard_t *t)
{
    uint8_t *p = dram_at(t);
    uint16_t v = (uint16_t) (p[0] | (p[1] << 8));
    t->col++;
    return v;
}

static void
buf_put(tcard_t *t, uint16_t v)
{
    uint8_t *p = dram_at(t);
    p[0]       = (uint8_t) v;
    p[1]       = (uint8_t) (v >> 8);
    t->col++;
}

/* ---- Host side ---------------------------------------------------------- */

static void
host_irq(tcard_t *t, int level)
{
    t->hirq = (uint8_t) level;
    if (t->cfg.host_irq)
        t->cfg.host_irq(t->cfg.ctx, level && !(t->hctl & 2));
}

/* The status the firmware set up in FCC0 goes out: bit 0 IRQ, 1 ERR, 4 last. */
static void
host_event(tcard_t *t, int drq)
{
    t->hstat = (uint8_t) (ST_DRDY | ST_DSC | (drq ? ST_DRQ : 0) | ((t->hsr & 2) ? ST_ERR : 0));
    if (!drq && !(t->hsr & 0x10))
        t->hstat = ST_BSY;
    if (t->hsr & 1)
        host_irq(t, 1);
}

static void
host_sector_done(tcard_t *t)
{
    t->eng   = 0;
    t->done  = 1;
    t->hstat = (t->hsr & 0x10) ? (uint8_t) (t->hstat & ~ST_DRQ) : ST_BSY;
}

uint16_t
tcard_inw(tcard_t *t)
{
    uint16_t v;

    if (t->eng != 1)
        return 0xffff;
    v = buf_get(t);
    if (t->col >= 256)
        host_sector_done(t);
    return v;
}

void
tcard_outw(tcard_t *t, uint16_t v)
{
    if (t->eng != 2)
        return;
    buf_put(t, v);
    if (t->col >= 256)
        host_sector_done(t);
}

static void
host_log(tcard_t *t, int out, int reg, uint8_t v)
{
    uint32_t key = 0x1000000u | ((uint32_t) out << 16) | ((uint32_t) reg << 8) | v;

    if (t->cfg.log_level < 2 || key == t->hlog)
        return;
    t->hlog = key;
    tlog(t, 2, "        host %s %d %02X", out ? "out" : "in ", reg, v);
}

uint8_t
tcard_inb(tcard_t *t, int reg)
{
    uint8_t v;

    switch (reg) {
        case 0:
            return (uint8_t) tcard_inw(t);
        case 1:
            v = t->herr;
            break;
        case 7:
            host_irq(t, 0);
            v = t->hstat;
            break;
        case 8:
            v = t->hstat;
            break;
        default:
            v = t->hreg[reg];
            break;
    }
    host_log(t, 0, reg, v);
    return v;
}

void
tcard_outb(tcard_t *t, int reg, uint8_t v)
{
    host_log(t, 1, reg, v);
    switch (reg) {
        case 0:
            tcard_outw(t, v);
            break;
        case 7:
            tlog(t, 1, "host cmd %02X 1F1-6: %02X %02X %02X %02X %02X %02X", v, t->hreg[1], t->hreg[2], t->hreg[3], t->hreg[4],
                 t->hreg[5], t->hreg[6]);
            t->hreg[7] = v;
            if (t->eng == 1 || t->eng == 2) {
                t->eng  = 0;
                t->done = 1;
            }
            t->hstat = ST_BSY;
            host_irq(t, 0);
            irq_raise(t, 1);
            break;
        case 8:
            if ((v & 4) && !(t->hctl & 4)) {
                if (t->eng == 1 || t->eng == 2) {
                    t->eng  = 0;
                    t->done = 1;
                }
                t->hsr   = 0;
                t->hstat = ST_BSY;
                t->hirq  = 0;
                irq_raise(t, 1);
            }
            t->hctl = v;
            host_irq(t, t->hirq);
            break;
        default:
            t->hreg[reg] = v;
            if (reg == 1) /* one register for both: POST reads back what it wrote */
                t->herr = v;
            break;
    }
}

/* ---- Drives ------------------------------------------------------------- */

static int
chan_drive(const tchan_t *c, int ch)
{
    return ch * 2 + ((c->dh >> 4) & 1);
}

static void
chan_fail(tcard_t *t, int ch, uint8_t err)
{
    tchan_t *c = &t->chan[ch];

    c->status = ST_DRDY | ST_DSC | ST_ERR;
    c->error  = err;
    c->dir    = 0;
    c->irq    = 1;
    t->n_err++;
    tlog(t, 1, "  drive %d command %02X failed, error %02X", chan_drive(c, ch), c->cmd, err);
}

static int64_t
chan_address(tcard_t *t, int n, const tchan_t *c)
{
    const tdrive_cfg_t *d = &t->cfg.drive[n];
    int64_t             a;

    if (c->dh & 0x40) {
        if (d->no_lba)
            return -1;
        a = c->sec | (c->cl << 8) | ((uint32_t) c->ch << 16) | ((uint32_t) (c->dh & 15) << 24);
    } else {
        if (!c->sec || c->sec > t->geo[n].spt || (c->dh & 15) >= t->geo[n].heads)
            return -1;
        a = ((int64_t) (c->cl | (c->ch << 8)) * t->geo[n].heads + (c->dh & 15)) * t->geo[n].spt + c->sec - 1;
    }
    return (a < d->sectors) ? a : -1;
}

static void
id_string(uint16_t *w, const char *s, int words)
{
    char   b[41];
    size_t n = strlen(s);

    memset(b, ' ', sizeof(b));
    memcpy(b, s, n < (size_t) words * 2 ? n : (size_t) words * 2);
    for (int i = 0; i < words; i++)
        w[i] = (uint16_t) (((uint8_t) b[i * 2] << 8) | (uint8_t) b[i * 2 + 1]);
}

static void
identify(tcard_t *t, int n, uint8_t *buf)
{
    const tdrive_cfg_t *d = &t->cfg.drive[n];
    uint16_t            w[256];

    memset(w, 0, sizeof(w));
    w[0] = 0x0040;
    w[1] = d->cyls;
    w[3] = d->heads;
    w[4] = (uint16_t) (d->spt * 512);
    w[5] = 512;
    w[6] = d->spt;
    id_string(&w[10], d->serial, 10);
    id_string(&w[23], d->fw, 4);
    id_string(&w[27], d->model, 20);
    w[53] = 1;
    w[54] = d->cyls;
    w[55] = d->heads;
    w[56] = d->spt;
    if (!d->no_lba) {
        w[49] = 0x0200;
        w[60] = (uint16_t) d->sectors;
        w[61] = (uint16_t) (d->sectors >> 16);
    }
    for (int i = 0; i < 256; i++) {
        buf[i * 2]     = (uint8_t) w[i];
        buf[i * 2 + 1] = (uint8_t) (w[i] >> 8);
    }
}

static void
chan_command(tcard_t *t, int ch, uint8_t cmd)
{
    tchan_t *c = &t->chan[ch];
    int      n = chan_drive(c, ch);
    int64_t  a;

    if (!t->cfg.drive[n].sectors)
        return;
    if ((cmd & 0xf0) == 0x10 || (cmd & 0xf0) == 0x70)
        cmd &= 0xf0;
    c->cmd    = cmd;
    c->error  = 0;
    c->irq    = 0;
    c->status = ST_BSY;
    c->dir    = 0;
    c->pos    = 0;
    c->left   = c->cnt ? c->cnt : 256;
    a         = chan_address(t, n, c);
    tlog(t, 1, "  drive %d cmd %02X cnt %02X sec %02X cyl %02X%02X dh %02X -> %s %lld", n, cmd, c->cnt, c->sec, c->ch, c->cl, c->dh,
         (c->dh & 0x40) ? "LBA" : "CHS", (long long) a);
    c->lba = (a < 0) ? UINT32_MAX : (uint32_t) a;
    if (cmd == 0x91) {
        t->geo[n].heads = (uint8_t) ((c->dh & 15) + 1);
        t->geo[n].spt   = c->cnt ? c->cnt : t->cfg.drive[n].spt;
    }
    if (cmd == 0xe8)
        c->left = 1;
    if ((cmd == 0x30 && a >= 0) || cmd == 0xe8) {
        c->dir    = 2;
        c->status = ST_DRDY | ST_DSC | ST_DRQ;
        c->ev     = 0;
        return;
    }
    event_at(t, &c->ev, T_DRIVE_CMD);
}

static void
chan_event(tcard_t *t, int ch)
{
    tchan_t            *c = &t->chan[ch];
    int                 n = chan_drive(c, ch);
    const tdrive_cfg_t *d = &t->cfg.drive[n];

    c->ev = 0;
    if (!c->cmd) { /* end of reset */
        c->status = ST_DRDY | ST_DSC;
        c->error  = 1;
        c->cnt = c->sec = 1;
        c->cl = c->ch = 0;
        c->dh         = 0xa0;
        return;
    }
    switch (c->cmd) {
        case 0x20:
        case 0x21:
            if (c->lba >= d->sectors) {
                chan_fail(t, ch, 0x10);
                return;
            }
            if (t->cfg.read(t->cfg.ctx, n, c->lba, c->buf)) {
                chan_fail(t, ch, 0x40);
                return;
            }
            t->n_rd++;
            c->dir    = 1;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC | ST_DRQ;
            break;
        case 0x30:
            if (c->lba >= d->sectors) {
                chan_fail(t, ch, 0x10);
                return;
            }
            if (t->cfg.write(t->cfg.ctx, n, c->lba, c->buf)) {
                chan_fail(t, ch, 0x40);
                return;
            }
            t->n_wr++;
            c->lba++;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC;
            if (--c->left)
                c->status |= ST_DRQ;
            else
                c->dir = 0;
            break;
        case 0x40:
        case 0x41:
            if (c->lba >= d->sectors || d->sectors - c->lba < c->left) {
                chan_fail(t, ch, 0x10);
                return;
            }
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x90:
            c->error  = 1;
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0xec:
            identify(t, n, c->buf);
            c->left   = 1;
            c->dir    = 1;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC | ST_DRQ;
            break;
        case 0xe4: /* READ BUFFER */
            c->left   = 1;
            c->dir    = 1;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC | ST_DRQ;
            break;
        case 0xe8: /* WRITE BUFFER */
            c->dir    = 0;
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x10:
        case 0x70:
        case 0x91:
        case 0x94 ... 0x97:
        case 0x99:
        case 0xe0 ... 0xe3:
        case 0xe6:
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x98:
        case 0xe5:
            c->cnt    = 0xff;
            c->status = ST_DRDY | ST_DSC;
            break;
        default:
            chan_fail(t, ch, 0x04);
            return;
    }
    c->irq = 1;
}

static uint16_t
chan_data_r(tcard_t *t, int ch)
{
    tchan_t *c = &t->chan[ch];
    uint16_t v;

    if (c->dir != 1 || !(c->status & ST_DRQ))
        return 0xffff;
    v = (uint16_t) (c->buf[c->pos] | (c->buf[c->pos + 1] << 8));
    c->pos += 2;
    if (c->pos == 512) {
        c->pos    = 0;
        c->status = ST_DRDY | ST_DSC;
        if (--c->left) {
            c->lba++;
            c->status = ST_BSY;
            event_at(t, &c->ev, T_DRIVE_NEXT);
        } else
            c->dir = 0;
    }
    return v;
}

static void
chan_data_w(tcard_t *t, int ch, uint16_t v)
{
    tchan_t *c = &t->chan[ch];

    if (c->dir != 2 || !(c->status & ST_DRQ))
        return;
    c->buf[c->pos]     = (uint8_t) v;
    c->buf[c->pos + 1] = (uint8_t) (v >> 8);
    c->pos += 2;
    if (c->pos == 512) {
        c->status = ST_BSY;
        event_at(t, &c->ev, T_DRIVE_NEXT);
    }
}

static uint8_t
chan_in(tcard_t *t, int ch, int reg)
{
    tchan_t *c = &t->chan[ch];

    if (!t->cfg.drive[ch * 2].sectors && !t->cfg.drive[ch * 2 + 1].sectors)
        return 0xff; /* empty cable */
    if (!t->cfg.drive[chan_drive(c, ch)].sectors)
        return 0x00;
    switch (reg) {
        case 0:
            return (uint8_t) chan_data_r(t, ch);
        case 1:
            return c->error;
        case 2:
            return c->cnt;
        case 3:
            return c->sec;
        case 4:
            return c->cl;
        case 5:
            return c->ch;
        case 6:
            return c->dh;
        case 7:
            c->irq = 0;
            return c->status;
        default:
            return c->status;
    }
}

static void
chan_out(tcard_t *t, int ch, int reg, uint8_t v)
{
    tchan_t *c = &t->chan[ch];

    switch (reg) {
        case 0: chan_data_w(t, ch, v); break;
        case 1: c->feat = v; break;
        case 2: c->cnt = v; break;
        case 3: c->sec = v; break;
        case 4: c->cl = v; break;
        case 5: c->ch = v; break;
        case 6: c->dh = v; break;
        case 7: chan_command(t, ch, v); break;
        default:
            if (v & 4) {
                c->status = ST_BSY;
                c->cmd    = 0;
                c->dir    = 0;
                c->irq    = 0;
                c->ev     = 0;
                for (int i = 0; i < 2; i++) {
                    t->geo[ch * 2 + i].heads = t->cfg.drive[ch * 2 + i].heads;
                    t->geo[ch * 2 + i].spt   = t->cfg.drive[ch * 2 + i].spt;
                }
            } else if (c->ctl & 4)
                event_at(t, &c->ev, T_RESET);
            c->ctl = v;
            break;
    }
}

/* ---- EEPROM (93C46) ----------------------------------------------------- */

static void
eeprom_lines(tcard_t *t, int cs, int di, int sk)
{
    if (!cs) {
        t->ee_state = 0;
        t->ee_do    = 1;
    } else if (sk && !t->ee_sk) {
        switch (t->ee_state) {
            case 0:
                if (di) {
                    t->ee_state = 1;
                    t->ee_bits  = 0;
                    t->ee_shift = 0;
                }
                break;
            case 1:
                t->ee_shift = (t->ee_shift << 1) | (uint32_t) di;
                if (++t->ee_bits < 8)
                    break;
                t->ee_bits = 0;
                switch (t->ee_shift >> 6) {
                    case 2:
                        t->ee_shift = t->ee[t->ee_shift & 63];
                        t->ee_do    = 0;
                        t->ee_state = 2;
                        break;
                    case 1:
                        t->ee_shift = (t->ee_shift & 63) << 16;
                        t->ee_state = 3;
                        break;
                    case 3:
                        if (t->ee_wen)
                            t->ee[t->ee_shift & 63] = 0xffff;
                        t->ee_state = 4;
                        break;
                    default:
                        if ((t->ee_shift >> 4) == 3)
                            t->ee_wen = 1;
                        else if ((t->ee_shift >> 4) == 0)
                            t->ee_wen = 0;
                        t->ee_state = 4;
                        break;
                }
                break;
            case 2:
                t->ee_do = (t->ee_shift >> 15) & 1;
                t->ee_shift <<= 1;
                break;
            case 3:
                t->ee_shift = (t->ee_shift & 0xffff0000) | (((t->ee_shift & 0x7fff) << 1) | (uint32_t) di);
                if (++t->ee_bits == 16) {
                    if (t->ee_wen) {
                        t->ee[t->ee_shift >> 16] = (uint16_t) t->ee_shift;
                        t->ee_writes++;
                    }
                    t->ee_state = 4;
                }
                break;
            default:
                break;
        }
    }
    t->ee_cs = (uint8_t) cs;
    t->ee_sk = (uint8_t) sk;
}

/* ---- Gate array --------------------------------------------------------- */

/* A write to the page register starts whatever FCB0 and FCC0 select. */
static void
page_write(tcard_t *t)
{
    if (t->ctl & 0x80) {
        t->done = 0;
        if (t->ctl & 0x10) {
            t->eng = (t->ctl & 0x40) ? 1 : 2;
            host_event(t, 1);
        } else {
            if (t->hsr & 0x20) /* the flush command ends with FCB0 still on the drive */
                host_event(t, 0);
            t->eng    = (t->ctl & 0x40) ? 4 : 3;
            t->eng_ch = (t->ctl & 4) ? 1 : 0;
            event_at(t, &t->eng_ev, T_ENGINE);
        }
        return;
    }
    t->done = 1;
    if (t->hsr & 0x20)
        host_event(t, 0);
}

static void
engine_event(tcard_t *t)
{
    tchan_t *c  = &t->chan[t->eng_ch];
    int      rd = t->eng == 3;

    t->eng_ev = 0;
    if (t->eng != 3 && t->eng != 4)
        return;
    if (!(c->status & ST_DRQ) || c->dir != (rd ? 1 : 2)) {
        event_at(t, &t->eng_ev, US(20));
        return;
    }
    for (; t->col < 256;) {
        if (rd)
            buf_put(t, chan_data_r(t, t->eng_ch));
        else
            chan_data_w(t, t->eng_ch, buf_get(t));
    }
    t->eng  = 0;
    t->done = 1;
}

enum { R_CTL, R_IRQ, R_EE };

static int
reg_kind(const tcard_t *t, uint32_t a)
{
    if (t->cfg.chip == TC_BA69C10) {
        if (a == 0xfcc1)
            return R_CTL;
        if (a == 0xfcf1)
            return R_IRQ;
        if (a == 0xfcd1)
            return R_EE;
    } else {
        if (a == 0xfcb0)
            return R_CTL;
        if (a == 0xfcb1)
            return R_IRQ;
        if (a == 0xfcc1)
            return R_EE;
    }
    return -1;
}

static uint8_t
mmio_rb(tcard_t *t, uint32_t a)
{
    if (a >= 0xfd00 && a < 0xfd80) {
        int ch = (a >> 6) & 1, r = a & 0x3f;

        if (r < 0x10)
            return chan_in(t, ch, r >> 1);
        return (r == 0x2c) ? chan_in(t, ch, 8) : 0xff;
    }
    switch (reg_kind(t, a)) {
        case R_CTL:
            return t->ctl;
        case R_IRQ:
            return (uint8_t) ((t->chan[0].irq ? 8 : 0) | (t->chan[1].irq ? 4 : 0));
        default:
            break;
    }
    switch (a) {
        case 0xfc80:
            return t->map80;
        case 0xfc81:
            return t->map81;
        case 0xfca1:
            return (uint8_t) ((t->done ? 8 : 0) | t->ee_do);
        case 0xfcc0:
            return t->hsr;
        case 0xfcd2 ... 0xfcde:
            return t->hreg[(a - 0xfcd0) >> 1];
        case 0xfce0:
            return (uint8_t) t->refresh++;
        case 0xfce1:
            return 0;
        default:
            break;
    }
    tlog(t, 1, "CPU reads unknown register %04X at %04X", a, t->cpu.op_ip);
    return 0xff;
}

static void
mmio_wb(tcard_t *t, uint32_t a, uint8_t v)
{
    if (a >= 0xfd00 && a < 0xfd80) {
        int ch = (a >> 6) & 1, r = a & 0x3f;

        if (r < 0x10)
            chan_out(t, ch, r >> 1, v);
        else if (r == 0x2c)
            chan_out(t, ch, 8, v);
        return;
    }
    switch (reg_kind(t, a)) {
        case R_CTL:
            t->ctl = v;
            if (!(v & 0x80) && t->eng >= 3) {
                t->eng  = 0;
                t->done = 1;
            }
            return;
        case R_EE:
            eeprom_lines(t, v >> 7, (v >> 2) & 1, (v >> 6) & 1);
            return;
        default:
            break;
    }
    switch (a) {
        case 0xfc80:
            t->map80 = v;
            break;
        case 0xfc81:
            t->map81 = v;
            break;
        case 0xfc90:
            t->page = (uint16_t) ((t->page & 0xff00) | v);
            page_write(t);
            break;
        case 0xfca0:
            t->col = v;
            break;
        case 0xfcc0:
            t->hsr = v;
            break;
        case 0xfcd2:
            t->herr = v;
            break;
        case 0xfcd0:
            break;
        case 0xfcd4 ... 0xfcde:
            t->hreg[(a - 0xfcd0) >> 1] = v;
            break;
        case 0xfcf0:
            t->sleep = 1;
            break;
        default:
            tlog(t, 1, "CPU writes unknown register %04X = %02X at %04X", a, v, t->cpu.op_ip);
            break;
    }
}

/* ---- CPU memory --------------------------------------------------------- */

static int
is_rom(const tcard_t *t, uint32_t a)
{
    return a >= 0xf0000 || (a >= 0x10000 && a < 0x20000 && !(t->map81 & 0x10));
}

static uint8_t
mem_rb(void *ctx, uint32_t a)
{
    tcard_t *t = ctx;

    a &= 0xfffff;
    if (a >= 0xfc00 && a < 0x10000)
        return (a >= 0xfe00) ? (uint8_t) buf_get(t) : mmio_rb(t, a);
    return is_rom(t, a) ? t->rom[a & 0xffff] : t->ram[a];
}

static uint16_t
mem_rw(void *ctx, uint32_t a)
{
    tcard_t *t = ctx;

    a &= 0xfffff;
    if (a >= 0xfe00 && a < 0x10000)
        return buf_get(t);
    return (uint16_t) (mem_rb(ctx, a) | (mem_rb(ctx, a + 1) << 8));
}

static void
mem_wb(void *ctx, uint32_t a, uint8_t v)
{
    tcard_t *t = ctx;

    a &= 0xfffff;
    if (a >= 0xfc00 && a < 0x10000) {
        if (a >= 0xfe00)
            buf_put(t, v);
        else
            mmio_wb(t, a, v);
    } else if (!is_rom(t, a))
        t->ram[a] = v;
}

static void
mem_ww(void *ctx, uint32_t a, uint16_t v)
{
    tcard_t *t = ctx;

    a &= 0xfffff;
    if (a >= 0xfe00 && a < 0x10000)
        buf_put(t, v);
    else if (a == 0xfc90) {
        t->page = v;
        page_write(t);
    } else if (a == 0xfce0)
        t->refresh = 0;
    else {
        mem_wb(ctx, a, (uint8_t) v);
        mem_wb(ctx, a + 1, (uint8_t) (v >> 8));
    }
}

static uint8_t
io_inb(void *ctx, uint16_t p)
{
    tlog(ctx, 1, "CPU in %04X", p);
    return 0xff;
}

static uint16_t
io_inw(void *ctx, uint16_t p)
{
    tlog(ctx, 1, "CPU inw %04X", p);
    return 0xffff;
}

static void
io_outb(void *ctx, uint16_t p, uint8_t v)
{
    tlog(ctx, 1, "CPU out %04X %02X", p, v);
}

static void
io_outw(void *ctx, uint16_t p, uint16_t v)
{
    tlog(ctx, 1, "CPU outw %04X %04X", p, v);
}

/* ---- Running ------------------------------------------------------------ */

static void
events(tcard_t *t)
{
    if (t->tick_ev <= t->now) {
        t->tick_ev += US(TCARD_TICK_US);
        irq_raise(t, 2);
    }
    if (t->eng_ev && t->eng_ev <= t->now)
        engine_event(t);
    for (int i = 0; i < 2; i++)
        if (t->chan[i].ev && t->chan[i].ev <= t->now)
            chan_event(t, i);
}

static uint64_t
next_event(const tcard_t *t, uint64_t end)
{
    if (t->tick_ev < end)
        end = t->tick_ev;
    if (t->eng_ev && t->eng_ev < end)
        end = t->eng_ev;
    for (int i = 0; i < 2; i++)
        if (t->chan[i].ev && t->chan[i].ev < end)
            end = t->chan[i].ev;
    return end;
}

void
tcard_run(tcard_t *t, uint32_t clocks)
{
    uint64_t end = t->now + clocks;

    while (t->now < end) {
        t->slice_end = next_event(t, end);
        if (t->slice_end > t->now) {
            if (t->cpu.stop || t->sleep) {
                t->now = t->slice_end;
            } else {
                t->running    = 1;
                t->cpu.cycles = (int32_t) (t->slice_end - t->now);
                while (t->cpu.cycles > 0 && !t->sleep) {
                    uint32_t cs = t->cpu.s[C186_CS];

                    if (t->cfg.log_level >= 3)
                        tlog(t, 3, "%04X:%04X ax %04X bx %04X cx %04X dx %04X si %04X di %04X bp %04X", cs, t->cpu.ip,
                             t->cpu.r[C186_AX], t->cpu.r[C186_BX], t->cpu.r[C186_CX], t->cpu.r[C186_DX], t->cpu.r[C186_SI],
                             t->cpu.r[C186_DI], t->cpu.r[C186_BP]);
                    cpu186_step(&t->cpu);
                    cs = t->cpu.s[C186_CS];
                    if (cs != 0x1a00 && cs != 0x0800 && cs < 0xf000 && !t->cpu.stop)
                        t->cpu.stop = C186_WILD;
                    if (t->cpu.stop) {
                        char line[256];

                        tcard_describe(t, line, sizeof(line));
                        tlog(t, 0, "CARD CPU STOPPED: %s", line);
                        break;
                    }
                }
                t->now     = t->cpu.stop ? t->slice_end : cur(t);
                t->running = 0;
            }
        }
        events(t);
    }
}

void
tcard_describe(tcard_t *t, char *buf, int len)
{
    static const char *why[] = { "running", "bad opcode", "divide error", "halted", "left the ROM" };
    const cpu186_t    *c     = &t->cpu;

    snprintf(buf, (size_t) len,
             "%s at %04X:%04X (from %04X) AX=%04X BX=%04X CX=%04X DX=%04X SI=%04X DI=%04X BP=%04X SP=%04X DS=%04X ES=%04X | hstat %02X "
             "FCB0 %02X FCC0 %02X engine %d done %d",
             why[c->stop], c->s[C186_CS], c->ip, c->op_ip, c->r[C186_AX], c->r[C186_BX], c->r[C186_CX], c->r[C186_DX],
             c->r[C186_SI], c->r[C186_DI], c->r[C186_BP], c->r[C186_SP], c->s[C186_DS], c->s[C186_ES], t->hstat, t->ctl, t->hsr,
             t->eng, t->done);
}

void
tcard_reset(tcard_t *t)
{
    cpu186_reset(&t->cpu);
    t->cpu.intr  = 1;
    t->pend      = 0;
    t->tick_ev   = t->now + US(TCARD_TICK_US);
    t->map81     = 0;
    t->map80     = 0;
    t->ctl       = 0x3f;
    t->hsr       = 0;
    t->page = t->col = 0;
    t->done          = 1;
    t->sleep         = 0;
    t->eng           = 0;
    t->eng_ev        = 0;
    memset(t->hreg, 0, sizeof(t->hreg));
    t->herr  = 0;
    t->hstat = ST_BSY;
    t->hctl  = 0;
    t->ee_cs = t->ee_sk = t->ee_state = t->ee_wen = 0;
    t->ee_do                                      = 1;
    host_irq(t, 0);
    for (int i = 0; i < 4; i++) {
        t->geo[i].heads = t->cfg.drive[i].heads;
        t->geo[i].spt   = t->cfg.drive[i].spt;
    }
    for (int i = 0; i < 2; i++) {
        memset(&t->chan[i], 0, sizeof(tchan_t));
        t->chan[i].status = ST_BSY;
        t->chan[i].ev     = t->now + T_RESET;
    }
}

tcard_t *
tcard_new(const tcard_cfg_t *cfg)
{
    tcard_t *t = calloc(1, sizeof(tcard_t));

    if (!t)
        return NULL;
    t->cfg  = *cfg;
    t->dram = calloc(cfg->dram_pages + cfg->dram_pages2 + 1, 512);
    memcpy(t->rom, cfg->rom, sizeof(t->rom));
    memcpy(t->ee, cfg->eeprom, sizeof(t->ee));
    t->cpu.ctx      = t;
    t->cpu.rb       = mem_rb;
    t->cpu.rw       = mem_rw;
    t->cpu.wb       = mem_wb;
    t->cpu.ww       = mem_ww;
    t->cpu.inb      = io_inb;
    t->cpu.inw      = io_inw;
    t->cpu.outb     = io_outb;
    t->cpu.outw     = io_outw;
    t->cpu.intack   = intack;
    t->cpu.stop_div = 1;
    tcard_reset(t);
    return t;
}
