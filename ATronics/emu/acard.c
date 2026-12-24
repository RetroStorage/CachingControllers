/*
 * See acard.h. The register model comes from how the firmware 4.21 uses the chip;
 * nothing was measured on a card. The drives and the EEPROM are those of tcard.c.
 *
 * Guesses that matter:
 * - 16-bit way (C002h = 0): a sector takes the low halves of the 256 double words of
 *   the 1 KB that pages P and P^200h make up. So it destroys both.
 * - 16-bit accesses by the PC while C006h bit 3 is set lose every second word.
 * - With the error bit in C003h the PC gets no data: the engine is done at once.
 * - A reset by the PC (3F6h) sets busy by itself and ends a transfer that is running.
 * - A command from the PC sets busy by itself, and writing C000h with bit 4 of C003h set shows "done".
 * - The CPU's port FF2Eh reads the waiting interrupts (as in the 80188 manual; the original never reads it).
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "acard.h"

#define US(n)        ((uint64_t) (n) * (ACARD_HZ / 1000000))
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
tlog(acard_t *t, int level, const char *fmt, ...)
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

static void
violation(acard_t *t, const char *what)
{
    if (++t->violations <= 10)
        tlog(t, 0, "CHIP: %s at %04X, page %04X, C003 %02X, C004 %02X, column %u", what, t->cpu.op_ip, t->page, t->c[3], t->c[4], t->col);
}

static uint64_t
cur(const acard_t *t)
{
    return t->running ? t->slice_end - (uint64_t) (int64_t) t->cpu.cycles : t->now;
}

static void
event_at(acard_t *t, uint64_t *ev, uint64_t delay)
{
    uint64_t now = cur(t);

    *ev = now + delay;
    if (t->running && *ev < t->slice_end) {
        t->slice_end  = *ev;
        t->cpu.cycles = (int32_t) (*ev - now);
    }
}

/* ---- The 80188's interrupt controller. INT0 before INT1 before the timer. ---- */

#define IRQ_TIMER 0x01
#define IRQ_INT0  0x10 /* the PC reset the card */
#define IRQ_INT1  0x20 /* the PC wrote a command */

static const uint8_t irq_prio[3] = { IRQ_INT0, IRQ_INT1, IRQ_TIMER };

static int
irq_next(const acard_t *t)
{
    for (int i = 0; i < 3; i++) {
        if (t->irq_srv & irq_prio[i])
            return 0;
        if (t->irq_req & ~t->irq_mask & irq_prio[i])
            return irq_prio[i];
    }
    return 0;
}

static void
irq_update(acard_t *t)
{
    t->cpu.irq_line = irq_next(t) != 0;
}

static void
irq_raise(acard_t *t, uint8_t src)
{
    t->irq_req |= src;
    irq_update(t);
}

static int
intack(void *ctx)
{
    acard_t *t = ctx;
    int      s = irq_next(t);

    t->irq_req = (uint8_t) (t->irq_req & ~s);
    t->irq_srv = (uint8_t) (t->irq_srv | s);
    irq_update(t);
    return s == IRQ_INT0 ? 0x0c : s == IRQ_INT1 ? 0x0d : 0x13;
}

static void
irq_eoi(acard_t *t)
{
    for (int i = 0; i < 3; i++)
        if (t->irq_srv & irq_prio[i]) {
            t->irq_srv = (uint8_t) (t->irq_srv & ~irq_prio[i]);
            break;
        }
    irq_update(t);
}

/* ---- Cache memory ------------------------------------------------------- */

/* The byte at the engine's place. */
static uint8_t *
dram_at(acard_t *t)
{
    static uint8_t junk;
    uint32_t       page = t->page, col = t->col & 511, n;

    if (!(t->c[2] & 0x80)) { /* bits 11 and 13 come in as 9 and 11 */
        uint32_t w = col >> 1;
        page       = (t->page & 0xd5ffu) | (t->page & 0x200 ? 0x800 : 0) | (t->page & 0x800 ? 0x2000 : 0);
        page |= (w >> 7) << 9;
        col = (w & 127) * 4 + (col & 1);
    }
    n = page < 0x8000 ? t->cfg.pages[page >> 14] : 0;
    if (!n) {
        junk = 0xff;
        return &junk;
    }
    return t->dram[page >> 14] + ((page & 0x3fff) % n) * 512 + col;
}

static uint8_t
buf_get(acard_t *t)
{
    uint8_t v = *dram_at(t);
    t->col    = (t->col + 1) & 1023;
    return v;
}

static void
buf_put(acard_t *t, uint8_t v)
{
    *dram_at(t) = v;
    t->col      = (t->col + 1) & 1023;
}

/* ---- PC side ------------------------------------------------------------ */

static void
host_irq(acard_t *t, int level)
{
    t->hirq = (uint8_t) level;
    if (t->cfg.host_irq)
        t->cfg.host_irq(t->cfg.ctx, level && !(t->hctl & 2));
}

/* The status in C003h goes out: bit 0 interrupt, 1 error, 4 last. */
static void
host_event(acard_t *t, int drq)
{
    t->hstat = (uint8_t) (ST_DRDY | ST_DSC | (drq ? ST_DRQ : 0) | ((t->c[3] & 2) ? ST_ERR : 0));
    if (!drq && !(t->c[3] & 0x12))
        t->hstat = ST_BSY;
    if (t->c[3] & 1)
        host_irq(t, 1);
}

static void
host_moved(acard_t *t)
{
    if (t->col < 512)
        return;
    t->eng   = 0;
    t->done  = 1;
    t->hstat = ST_BSY; /* until the firmware says what comes next */
}

uint16_t
acard_inw(acard_t *t)
{
    uint16_t v;

    if (t->eng != 1)
        return 0xffff;
    v = buf_get(t);
    v = (uint16_t) (v | buf_get(t) << 8);
    if (t->c[6] & 8) {
        violation(t, "the PC reads 16 bits in the 32-bit way");
        t->col += 2;
    }
    host_moved(t);
    return v;
}

void
acard_outw(acard_t *t, uint16_t v)
{
    if (t->eng != 2)
        return;
    buf_put(t, (uint8_t) v);
    buf_put(t, (uint8_t) (v >> 8));
    if (t->c[6] & 8) {
        violation(t, "the PC writes 16 bits in the 32-bit way");
        t->col += 2;
    }
    host_moved(t);
}

uint32_t
acard_ind(acard_t *t)
{
    uint8_t  w = t->c[6];
    uint32_t v;

    t->c[6] = (uint8_t) (w & ~8);
    v       = acard_inw(t);
    v |= (uint32_t) acard_inw(t) << 16;
    t->c[6] = w;
    return v;
}

void
acard_outd(acard_t *t, uint32_t v)
{
    uint8_t w = t->c[6];

    t->c[6] = (uint8_t) (w & ~8);
    acard_outw(t, (uint16_t) v);
    acard_outw(t, (uint16_t) (v >> 16));
    t->c[6] = w;
}

static void
host_log(acard_t *t, int out, int reg, uint8_t v)
{
    uint32_t key = 0x1000000u | ((uint32_t) out << 16) | ((uint32_t) reg << 8) | v;

    if (t->cfg.log_level < 2 || key == t->hlog)
        return;
    t->hlog = key;
    tlog(t, 2, "        host %s %d %02X", out ? "out" : "in ", reg, v);
}

uint8_t
acard_inb(acard_t *t, int reg)
{
    uint8_t v = reg < 7 ? t->hreg[reg] : t->hstat;

    if (reg == 7)
        host_irq(t, 0);
    host_log(t, 0, reg, v);
    return v;
}

/* A command or a reset ends a data transfer with the PC. */
static void
host_break(acard_t *t)
{
    if (t->eng == 1 || t->eng == 2) {
        t->eng  = 0;
        t->done = 1;
    }
    t->hstat = ST_BSY;
}

void
acard_outb(acard_t *t, int reg, uint8_t v)
{
    host_log(t, 1, reg, v);
    switch (reg) {
        case 0:
            break;
        case 7:
            tlog(t, 1, "host cmd %02X 1F1-6: %02X %02X %02X %02X %02X %02X", v, t->hreg[1], t->hreg[2], t->hreg[3], t->hreg[4],
                 t->hreg[5], t->hreg[6]);
            t->hreg[7] = v;
            host_break(t);
            host_irq(t, 0);
            irq_raise(t, IRQ_INT1);
            break;
        case 8:
            if ((v & 4) && !(t->hctl & 4)) {
                tlog(t, 1, "host resets the card");
                host_break(t);
                t->hirq = 0;
                irq_raise(t, IRQ_INT0);
            }
            t->hctl = v;
            host_irq(t, t->hirq);
            break;
        default:
            t->hreg[reg] = v;
            break;
    }
}

/* ---- Drives ------------------------------------------------------------- */

static int
chan_drive(const achan_t *c, int ch)
{
    return ch * 2 + ((c->dh >> 4) & 1);
}

static void
chan_fail(acard_t *t, int ch, uint8_t err)
{
    achan_t *c = &t->chan[ch];

    if (c->lba != UINT32_MAX) { /* the registers say which sector failed */
        int      n = chan_drive(c, ch);
        uint32_t a = c->lba;

        if (c->dh & 0x40)
            c->sec = (uint8_t) a, c->cl = (uint8_t) (a >> 8), c->ch = (uint8_t) (a >> 16), c->dh = (uint8_t) ((c->dh & 0xf0) | (a >> 24));
        else {
            c->sec = (uint8_t) (a % t->geo[n].spt + 1), a /= t->geo[n].spt;
            c->dh  = (uint8_t) ((c->dh & 0xf0) | a % t->geo[n].heads), a /= t->geo[n].heads;
            c->cl = (uint8_t) a, c->ch = (uint8_t) (a >> 8);
        }
    }
    c->status = ST_DRDY | ST_DSC | ST_ERR;
    c->error  = err;
    c->dir    = 0;
    c->irq    = 1;
    t->n_err++;
    tlog(t, 1, "  drive %d command %02X failed, error %02X", chan_drive(c, ch), c->cmd, err);
}

static int64_t
chan_address(acard_t *t, int n, const achan_t *c)
{
    const adrive_cfg_t *d = &t->cfg.drive[n];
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
identify(acard_t *t, int n, uint8_t *buf)
{
    const adrive_cfg_t *d = &t->cfg.drive[n];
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
chan_command(acard_t *t, int ch, uint8_t cmd)
{
    achan_t *c = &t->chan[ch];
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
chan_event(acard_t *t, int ch)
{
    achan_t            *c = &t->chan[ch];
    int                 n = chan_drive(c, ch);
    const adrive_cfg_t *d = &t->cfg.drive[n];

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
                if (t->cfg.err_drq) { /* some drives offer the bad sector */
                    c->dir  = 1;
                    c->left = 1;
                    c->status |= ST_DRQ;
                }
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
chan_data_r(acard_t *t, int ch)
{
    achan_t *c = &t->chan[ch];
    uint16_t v;

    if (c->dir != 1 || !(c->status & ST_DRQ))
        return 0xffff;
    v = (uint16_t) (c->buf[c->pos] | (c->buf[c->pos + 1] << 8));
    c->pos += 2;
    if (c->pos == 512) {
        c->pos    = 0;
        c->status = (uint8_t) (ST_DRDY | ST_DSC | (c->status & ST_ERR));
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
chan_data_w(acard_t *t, int ch, uint16_t v)
{
    achan_t *c = &t->chan[ch];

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
chan_in(acard_t *t, int ch, int reg)
{
    achan_t *c = &t->chan[ch];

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
chan_out(acard_t *t, int ch, int reg, uint8_t v)
{
    achan_t *c = &t->chan[ch];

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
eeprom_lines(acard_t *t, int cs, int di, int sk)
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

/* ---- IDEC-2020L ---------------------------------------------------------- */

static int
eng_cpu(uint8_t v)
{
    return (v & 0xb0) == 0xb0;
}

/* A write to the page register starts whatever C004h and C003h select. */
static void
page_write(acard_t *t)
{
    uint8_t e = t->c[4];

    if (t->eng >= 3)
        violation(t, "new page while a drive transfer runs");
    if (t->open)
        violation(t, "new page, and the CPU's access isn't closed (C008h bit 6)");
    t->open = 0;
    t->col  = 0;
    t->eng  = 0;
    t->done = 1;
    if (!(e & 0x80) || eng_cpu(e)) {
        if (t->c[3] & 0x20)
            host_event(t, 0);
        return;
    }
    if (e & 0x10) {
        if (!(t->c[3] & 0x20)) { /* after a reset by the PC: nothing goes out, and it never gets done */
            t->done = 0;
            return;
        }
        if (t->c[3] & 2) {
            host_event(t, 0);
            return;
        }
        t->done = 0;
        t->eng  = (e & 0x40) ? 1 : 2;
        host_event(t, 1);
    } else {
        if (!(t->c[2] & 0x80))
            violation(t, "drive transfer in the 16-bit way");
        if (t->c[3] & 0x20) /* the flush command ends with C004h still on the drive */
            host_event(t, 0);
        t->done   = 0;
        t->eng    = (e & 0x40) ? 4 : 3;
        t->eng_ch = (e & 8) ? 0 : 1;
        event_at(t, &t->eng_ev, T_ENGINE);
    }
}

static void
engine_event(acard_t *t)
{
    achan_t *c  = &t->chan[t->eng_ch];
    int      rd = t->eng == 3;

    t->eng_ev = 0;
    if (t->eng != 3 && t->eng != 4)
        return;
    if (!(c->status & ST_DRQ) || c->dir != (rd ? 1 : 2)) {
        event_at(t, &t->eng_ev, US(20));
        return;
    }
    while (t->col < 512) {
        if (rd) {
            uint16_t v = chan_data_r(t, t->eng_ch);
            buf_put(t, (uint8_t) v);
            buf_put(t, (uint8_t) (v >> 8));
        } else {
            uint16_t v = buf_get(t);
            chan_data_w(t, t->eng_ch, (uint16_t) (v | buf_get(t) << 8));
        }
    }
    t->eng  = 0;
    t->done = 1;
}

static void
cpu_data(acard_t *t, int wr)
{
    if (!eng_cpu(t->c[4]) || ((t->c[4] & 0x40) == 0) != wr)
        violation(t, wr ? "CPU writes cache memory, engine set otherwise" : "CPU reads cache memory, engine set otherwise");
    if (t->col >= 512)
        violation(t, "CPU goes past the end of a page");
}

static uint8_t
mmio_rb(acard_t *t, uint32_t a)
{
    uint8_t v;

    if (a < 0xc00a)
        return a < 0xc002 ? (uint8_t) (t->page >> (a & 1) * 8) : t->c[a & 15];
    if (a >= 0xd000 && a < 0xd008)
        return chan_in(t, 0, a & 7);
    if (a >= 0xd100 && a < 0xd108)
        return chan_in(t, 1, a & 7);
    if (a > 0xd200 && a < 0xd208)
        return t->hreg[a & 7];
    switch (a) {
        case 0xd086:
        case 0xd186:
            return chan_in(t, a >> 8 & 1, 8);
        case 0xd280:
            cpu_data(t, 0);
            v       = buf_get(t);
            t->open = t->col < 512;
            return v;
        case 0xe000:
            return (uint8_t) ((t->done ? 8 : 0) | 4 | t->ee_do); /* bit 2: no parity error */
        case 0xf000: /* jumpers all open */
            return (uint8_t) ((t->chan[0].irq ? 8 : 0) | (t->chan[1].irq ? 4 : 0));
        default:
            violation(t, "CPU reads an unknown address");
            return 0xff;
    }
}

static void
mmio_wb(acard_t *t, uint32_t a, uint8_t v)
{
    if (a == 0xc000) { /* the firmware writes only a byte when the page doesn't matter */
        t->page = (uint16_t) ((t->page & 0xff00) | v);
        page_write(t);
    } else if (a >= 0xc002 && a < 0xc00a) {
        if (a == 0xc003)
            eeprom_lines(t, v >> 7, (v >> 2) & 1, (v >> 6) & 1);
        if (a == 0xc004 && t->eng && !(v & 0x80)) {
            t->eng  = 0;
            t->done = 1;
        }
        if (a == 0xc008 && (t->c[8] & ~v & 0x40))
            t->open = 0;
        t->c[a & 15] = v;
    } else if (a >= 0xd000 && a < 0xd008)
        chan_out(t, 0, a & 7, v);
    else if (a >= 0xd100 && a < 0xd108)
        chan_out(t, 1, a & 7, v);
    else if (a >= 0xd200 && a < 0xd208)
        t->hreg[a & 7] = v;
    else if (a == 0xd086 || a == 0xd186)
        chan_out(t, a >> 8 & 1, 8, v);
    else if (a == 0xd280) {
        cpu_data(t, 1);
        buf_put(t, v);
        t->open = t->col < 512;
    } else if (a != 0xd300 && a != 0xe000)
        violation(t, "CPU writes to an unknown address");
}

/* ---- CPU memory and ports ------------------------------------------------- */

static uint8_t
mem_rb(void *ctx, uint32_t a)
{
    acard_t *t = ctx;

    a &= 0xfffff;
    if (a < 0x8000)
        return t->ram[a];
    if (a >= 0xf8000)
        return t->rom[a & 0x7fff];
    return mmio_rb(t, a);
}

static uint16_t
mem_rw(void *ctx, uint32_t a)
{
    uint8_t lo = mem_rb(ctx, a);

    return (uint16_t) (lo | (mem_rb(ctx, a + 1) << 8));
}

static void
mem_wb(void *ctx, uint32_t a, uint8_t v)
{
    acard_t *t = ctx;

    a &= 0xfffff;
    if (a < 0x8000)
        t->ram[a] = v;
    else if (a < 0xf8000)
        mmio_wb(t, a, v);
    else
        violation(t, "CPU writes to the ROM");
}

static void
mem_ww(void *ctx, uint32_t a, uint16_t v)
{
    acard_t *t = ctx;

    a &= 0xfffff;
    if (a == 0xc000) {
        t->page = v;
        page_write(t);
        return;
    }
    mem_wb(ctx, a, (uint8_t) v);
    mem_wb(ctx, a + 1, (uint8_t) (v >> 8));
}

static uint16_t
io_inw(void *ctx, uint16_t p)
{
    acard_t *t = ctx;

    if (p == 0xff2e) /* interrupt requests */
        return (uint8_t) (t->irq_req & 0x30);
    if (p == 0xff28)
        return t->irq_mask;
    violation(t, "CPU reads an unknown port");
    return 0xffff;
}

static uint8_t
io_inb(void *ctx, uint16_t p)
{
    return (uint8_t) io_inw(ctx, p);
}

static void
io_outw(void *ctx, uint16_t p, uint16_t v)
{
    acard_t *t = ctx;

    switch (p) {
        case 0xff22:
            irq_eoi(t);
            break;
        case 0xff28:
            t->irq_mask = (uint8_t) v;
            irq_update(t);
            break;
        case 0xff32: case 0xff38: case 0xff3a: case 0xff3c: case 0xff3e:
        case 0xff60: case 0xff62:
        case 0xffa0: case 0xffa2: case 0xffa4: case 0xffa6: case 0xffa8:
            break;
        case 0xff66:
            event_at(t, &t->tick_ev, ACARD_TICK);
            break;
        default:
            violation(t, "CPU writes an unknown port");
    }
}

static void
io_outb(void *ctx, uint16_t p, uint8_t v)
{
    io_outw(ctx, p, v);
}

/* ---- Running ------------------------------------------------------------ */

static void
events(acard_t *t)
{
    if (t->tick_ev && t->tick_ev <= t->now) {
        t->tick_ev += ACARD_TICK;
        irq_raise(t, IRQ_TIMER);
    }
    if (t->eng_ev && t->eng_ev <= t->now)
        engine_event(t);
    for (int i = 0; i < 2; i++)
        if (t->chan[i].ev && t->chan[i].ev <= t->now)
            chan_event(t, i);
}

static uint64_t
next_event(const acard_t *t, uint64_t end)
{
    if (t->tick_ev && t->tick_ev < end)
        end = t->tick_ev;
    if (t->eng_ev && t->eng_ev < end)
        end = t->eng_ev;
    for (int i = 0; i < 2; i++)
        if (t->chan[i].ev && t->chan[i].ev < end)
            end = t->chan[i].ev;
    return end;
}

void
acard_run(acard_t *t, uint32_t clocks)
{
    uint64_t end = t->now + clocks;

    while (t->now < end) {
        t->slice_end = next_event(t, end);
        if (t->slice_end > t->now) {
            if (t->cpu.stop) {
                t->now = t->slice_end;
            } else {
                t->running    = 1;
                t->cpu.cycles = (int32_t) (t->slice_end - t->now);
                while (t->cpu.cycles > 0) {
                    if (t->cfg.log_level >= 3)
                        tlog(t, 3, "%04X:%04X ax %04X bx %04X cx %04X dx %04X si %04X di %04X bp %04X", t->cpu.s[C186_CS], t->cpu.ip,
                             t->cpu.r[C186_AX], t->cpu.r[C186_BX], t->cpu.r[C186_CX], t->cpu.r[C186_DX], t->cpu.r[C186_SI],
                             t->cpu.r[C186_DI], t->cpu.r[C186_BP]);
                    cpu186_step(&t->cpu);
                    if (t->cpu.s[C186_CS] < 0xf800 && !t->cpu.stop)
                        t->cpu.stop = C186_WILD;
                    if (t->cpu.stop) {
                        char line[256];

                        acard_describe(t, line, sizeof(line));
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
acard_describe(acard_t *t, char *buf, int len)
{
    static const char *why[] = { "running", "bad opcode", "divide error", "halted", "left the ROM" };
    const cpu186_t    *c     = &t->cpu;

    snprintf(buf, (size_t) len,
             "%s at %04X:%04X (from %04X) AX=%04X BX=%04X CX=%04X DX=%04X SI=%04X DI=%04X BP=%04X SP=%04X | hstat %02X C003 %02X C004 %02X "
             "engine %d done %d mask %02X busy %02X",
             why[c->stop], c->s[C186_CS], c->ip, c->op_ip, c->r[C186_AX], c->r[C186_BX], c->r[C186_CX], c->r[C186_DX], c->r[C186_SI],
             c->r[C186_DI], c->r[C186_BP], c->r[C186_SP], t->hstat, t->c[3], t->c[4], t->eng, t->done, t->irq_mask, t->ram[0x1d7]);
}

void
acard_reset(acard_t *t)
{
    cpu186_reset(&t->cpu);
    t->cpu.intr = 1;
    t->irq_req = t->irq_srv = 0;
    t->irq_mask             = 0xff;
    t->tick_ev              = 0;
    memset(t->c, 0, sizeof(t->c));
    t->page = t->col = 0;
    t->done          = 1;
    t->open          = 0;
    t->eng           = 0;
    t->eng_ev        = 0;
    memset(t->hreg, 0, sizeof(t->hreg));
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
        memset(&t->chan[i], 0, sizeof(achan_t));
        t->chan[i].status = ST_BSY;
        t->chan[i].ev     = t->now + T_RESET;
    }
}

acard_t *
acard_new(const acard_cfg_t *cfg)
{
    acard_t *t = calloc(1, sizeof(acard_t));

    if (!t)
        return NULL;
    t->cfg = *cfg;
    for (int i = 0; i < 2; i++)
        t->dram[i] = calloc(cfg->pages[i] + 1, 512);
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
    acard_reset(t);
    return t;
}
