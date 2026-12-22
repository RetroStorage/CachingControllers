/*
 * Promise caching VLB IDE controllers: gate array, EEPROM and drives.
 * The register model comes from the firmware's own use of the ports; see
 * ../DESIGN.md for what is known and what is guessed.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pcard.h"

#define US(n) ((uint64_t) (n) * (PCARD_HZ / 1000000))

#define T_DRIVE_CMD  US(200) /* command to first data or interrupt */
#define T_DRIVE_NEXT US(40)  /* between sectors */
#define T_ENGINE     US(60)  /* 512 bytes between the drive and card RAM */
#define T_RESET      US(2000)

#define ST_BSY  0x80
#define ST_DRDY 0x40
#define ST_DSC  0x10
#define ST_DRQ  0x08
#define ST_ERR  0x01

/* ---- Logging ------------------------------------------------------------ */

static void
plog(pcard_t *p, int level, const char *fmt, ...)
{
    char    line[256];
    va_list ap;

    if (!p->cfg.log || level > p->cfg.log_level)
        return;
    va_start(ap, fmt);
    vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    p->cfg.log(p->cfg.ctx, level, line);
}

/* ---- Time --------------------------------------------------------------- */

static uint64_t
cur_time(const pcard_t *p)
{
    return p->running ? p->slice_end - (uint64_t) (int64_t) p->cpu.cycles : p->now;
}

/* An event was scheduled: don't let the running CPU slice go past it. */
static void
event_at(pcard_t *p, uint64_t *ev, uint64_t delay)
{
    uint64_t now = cur_time(p);

    *ev = now + delay;
    if (p->running && *ev < p->slice_end) {
        p->slice_end  = *ev;
        p->cpu.cycles = (int32_t) (*ev - now);
    }
}

/* ---- Interrupts --------------------------------------------------------- */

static void
irq_update(pcard_t *p)
{
    p->cpu.irq_line = (p->pend & p->mask) && !p->blocked && !p->in_service;
}

static void
irq_raise(pcard_t *p, uint16_t src)
{
    p->pend |= src;
    irq_update(p);
}

static void
nmi_taken(void *ctx)
{
    ((pcard_t *) ctx)->in_service = 1;
}

/* ---- Card RAM ----------------------------------------------------------- */

/* Linear RAM address to a byte in p->ram, or -1 where nothing is fitted. */
static int64_t
ram_linear(const pcard_t *p, uint32_t a)
{
    return (a < p->ram_size) ? (int64_t) a : -1;
}

static int64_t
cpu_ram(const pcard_t *p, uint32_t a)
{
    uint32_t bank;

    if (a < 0x40000)
        return a;
    if (a >= 0x80000)
        return -1;
    a -= 0x40000;
    bank = p->bank >> 2;
    if (p->dram_cfg != 0xf879)
        return ram_linear(p, (bank << 18) + a);

    /* Not sized yet: bank 20h and up is the second SIMM bank, and each one
       repeats every (its size), which is how the firmware measures them. */
    if (bank < 0x20)
        return ((bank << 18) + a) % p->cfg.simm[0];
    if (!p->cfg.simm[1])
        return -1;
    return p->cfg.simm[0] + (((bank - 0x20) << 18) + a) % p->cfg.simm[1];
}

static uint8_t
mem_rb(void *ctx, uint32_t a)
{
    pcard_t *p = ctx;
    int64_t  r;

    if (a >= 0xf8000)
        return p->rom[a & 0x7fff];
    r = cpu_ram(p, a);
    return (r < 0) ? 0xff : p->ram[r];
}

static uint16_t
mem_rw(void *ctx, uint32_t a)
{
    pcard_t *p = ctx;

    if (a < 0x3ffff) {
        uint8_t *m = &p->ram[a];

        return (uint16_t) (m[0] | (m[1] << 8));
    }
    return (uint16_t) (mem_rb(ctx, a) | (mem_rb(ctx, (a + 1) & 0xfffff) << 8));
}

static void
mem_wb(void *ctx, uint32_t a, uint8_t v)
{
    pcard_t *p = ctx;
    int64_t  r = cpu_ram(p, a);

    if (r >= 0)
        p->ram[r] = v;
}

static void
mem_ww(void *ctx, uint32_t a, uint16_t v)
{
    mem_wb(ctx, a, (uint8_t) v);
    mem_wb(ctx, (a + 1) & 0xfffff, (uint8_t) (v >> 8));
}

uint8_t
pcard_peek(pcard_t *p, uint32_t a)
{
    return mem_rb(p, a & 0xfffff);
}

/* The block engines see RAM as one linear space in 256-byte units. */
static uint16_t
engine_rw(pcard_t *p, uint32_t a)
{
    int64_t r = ram_linear(p, a);

    return (r < 0) ? 0xffff : (uint16_t) (p->ram[r] | (p->ram[r + 1] << 8));
}

static void
engine_ww(pcard_t *p, uint32_t a, uint16_t v)
{
    int64_t r = ram_linear(p, a);

    if (r >= 0) {
        p->ram[r]     = (uint8_t) v;
        p->ram[r + 1] = (uint8_t) (v >> 8);
    }
}

/* ---- Host status and interrupt ------------------------------------------ */

static uint8_t
host_status(const pcard_t *p)
{
    uint8_t rdy = (uint8_t) (((p->hreg[6] & 0x10) ? p->drdy : p->drdy << 4) & 0x70);

    if (p->hctl & 4)
        return ST_BSY;
    if (p->he_mode)
        return (uint8_t) (rdy | ST_DRQ);
    if (p->hstat & 0x80)
        return ST_BSY;
    return (uint8_t) (rdy | ((p->hstat & 0x20) >> 3) | (p->hstat & 1));
}

static void
host_irq(pcard_t *p, int level)
{
    p->hirq = (uint8_t) level;
    if (p->cfg.host_irq)
        p->cfg.host_irq(p->cfg.ctx, p->irq_num, level && !(p->hctl & 2));
}

/* ---- Host engine -------------------------------------------------------- */

static void
host_engine_start(pcard_t *p, uint8_t mode)
{
    p->he_mode = mode & 0x0c;
    p->he_pos  = 0;
}

/* One sector has gone through: follow the descriptor chain or finish. */
static void
host_engine_sector(pcard_t *p)
{
    p->he_pos = 0;
    if (p->he_addr & 1) {
        uint32_t d = (uint32_t) p->he_next << 4;

        p->he_addr = engine_rw(p, d);
        p->he_next = engine_rw(p, d + 2);
        return;
    }
    p->he_mode = 0;
    irq_raise(p, PSRC_HOST_XFER);
}

uint16_t
pcard_host_inw(pcard_t *p)
{
    uint16_t v;

    if (p->he_mode != 8)
        return 0xffff;
    v = engine_rw(p, ((uint32_t) (p->he_addr & 0xfffe) << 8) + p->he_pos);
    p->he_pos += 2;
    if (p->he_pos == 512)
        host_engine_sector(p);
    return v;
}

void
pcard_host_outw(pcard_t *p, uint16_t v)
{
    if (p->he_mode != 4)
        return;
    engine_ww(p, ((uint32_t) (p->he_addr & 0xfffe) << 8) + p->he_pos, v);
    p->he_pos += 2;
    if (p->he_pos == 512)
        host_engine_sector(p);
}

/* ---- Host registers ----------------------------------------------------- */

static uint8_t
host_inb(pcard_t *p, int reg)
{
    uint8_t seq[4];

    /* 1F2h, 3F6h, 3F6h, 1F2h opens the timing register at 1F2h; 1F5h closes it. */
    memcpy(seq, p->hseq, 4);
    memmove(p->hseq, p->hseq + 1, 3);
    p->hseq[3] = (uint8_t) reg;

    switch (reg) {
        case 0:
            return (uint8_t) pcard_host_inw(p);
        case 1:
            return p->herr;
        case 2:
            if (p->htime_open)
                return p->htime;
            if (p->hseq[0] == 2 && p->hseq[1] == 8 && p->hseq[2] == 8)
                p->htime_open = 1;
            break;
        case 5:
            p->htime_open = 0;
            break;
        case 7:
            host_irq(p, 0);
            return host_status(p);
        case 8:
            return host_status(p);
        default:
            break;
    }
    return p->hreg[reg];
}

/* PC-side accesses in the log, without the repeats of a polling loop. */
static void
host_log(pcard_t *p, int out, int reg, uint8_t v)
{
    uint32_t key = 0x1000000u | ((uint32_t) out << 16) | ((uint32_t) reg << 8) | v;

    if (p->cfg.log_level < 2 || key == p->hlog)
        return;
    p->hlog = key;
    plog(p, 2, "        host %s %s %02X", out ? "out" : "in ", reg == 8 ? "3F6" : (const char *[]) { "1F0", "1F1", "1F2", "1F3", "1F4", "1F5", "1F6", "1F7" }[reg], v);
}

uint8_t
pcard_host_inb(pcard_t *p, int reg)
{
    uint8_t v = host_inb(p, reg);

    host_log(p, 0, reg, v);
    return v;
}

void
pcard_host_outb(pcard_t *p, int reg, uint8_t v)
{
    host_log(p, 1, reg, v);
    memset(p->hseq, 0xff, sizeof(p->hseq));
    switch (reg) {
        case 0:
            pcard_host_outw(p, v);
            break;
        case 2:
            if (p->htime_open) {
                p->htime = v & 0x7f;
                plog(p, 1, "host timing register = %02X", v);
                break;
            }
            p->hreg[2] = v;
            break;
        case 7:
            plog(p, 1, "host cmd %02X feat %02X cnt %02X sec %02X cyl %02X%02X dh %02X", v, p->hreg[1], p->hreg[2],
                 p->hreg[3], p->hreg[5], p->hreg[4], p->hreg[6]);
            p->hreg[7] = v;
            p->he_mode = 0;
            p->hstat   = 0x80;
            host_irq(p, 0);
            irq_raise(p, PSRC_HOST_CMD);
            break;
        case 8: {
            uint8_t old = p->hctl;

            p->hctl = v;
            if ((v & 4) && !(old & 4)) {
                plog(p, 1, "host soft reset");
                p->he_mode = 0;
                p->hstat   = 0x80;
                p->hirq    = 0;
                irq_raise(p, PSRC_HOST_SRST);
            }
            if (((v ^ old) & 2) || (v & 4))
                host_irq(p, p->hirq);
            break;
        }
        default:
            p->hreg[reg] = v;
            break;
    }
}

/* ---- Drives ------------------------------------------------------------- */

static int
chan_drive(const pcard_chan_t *c, int ch)
{
    return ch * 2 + ((c->dh >> 4) & 1);
}

static void
chan_irq(pcard_t *p, int ch)
{
    if (!(p->chan[ch].ctl & 2))
        irq_raise(p, ch ? PSRC_DRIVE_IRQ1 : PSRC_DRIVE_IRQ0);
}

static void
chan_fail(pcard_t *p, int ch, uint8_t err)
{
    pcard_chan_t *c = &p->chan[ch];

    c->status = ST_DRDY | ST_DSC | ST_ERR;
    c->error  = err;
    c->dir    = 0;
    p->n_drive_err++;
    plog(p, 1, "  drive %d command %02X failed, error %02X", chan_drive(c, ch), c->cmd, err);
    chan_irq(p, ch);
}

/* Task file to a linear sector number; -1 if off the disk. */
static int64_t
chan_address(const pcard_drive_t *d, const pcard_chan_t *c)
{
    int64_t a;

    if (c->dh & 0x40) {
        if (d->cfg.no_lba)
            return -1;
        a = c->sec | (c->cl << 8) | ((uint32_t) c->ch << 16) | ((uint32_t) (c->dh & 15) << 24);
    } else {
        if (!c->sec || c->sec > d->spt || (c->dh & 15) >= d->heads)
            return -1;
        a = ((int64_t) (c->cl | (c->ch << 8)) * d->heads + (c->dh & 15)) * d->spt + c->sec - 1;
    }
    return (a < d->cfg.sectors) ? a : -1;
}

static void
id_string(uint16_t *w, const char *s, int words)
{
    char t[41];

    memset(t, ' ', sizeof(t));
    memcpy(t, s, strlen(s) < (size_t) words * 2 ? strlen(s) : (size_t) words * 2);
    for (int i = 0; i < words; i++)
        w[i] = (uint16_t) (((uint8_t) t[i * 2] << 8) | (uint8_t) t[i * 2 + 1]);
}

static void
identify(const pcard_drive_t *d, uint8_t *buf)
{
    uint16_t w[256];
    uint32_t cur;
    uint16_t cc;

    memset(w, 0, sizeof(w));
    cc  = (uint16_t) (d->cfg.sectors / ((uint32_t) d->heads * d->spt) > 65535
                          ? 65535
                          : d->cfg.sectors / ((uint32_t) d->heads * d->spt));
    if (d->heads == d->cfg.heads && d->spt == d->cfg.spt)
        cc = d->cfg.cyls;
    cur   = (uint32_t) cc * d->heads * d->spt;
    w[0]  = 0x0040;
    w[1]  = d->cfg.cyls;
    w[3]  = d->cfg.heads;
    w[4]  = (uint16_t) (d->cfg.spt * 512);
    w[5]  = 512;
    w[6]  = d->cfg.spt;
    w[20] = 3;
    w[21] = 256;
    w[22] = 4;
    id_string(&w[10], d->cfg.serial, 10);
    id_string(&w[23], d->cfg.fw, 4);
    id_string(&w[27], d->cfg.model, 20);
    w[49] = d->cfg.no_lba ? 0 : 0x0200;
    w[51] = 0x0200;
    w[53] = 1;
    w[54] = cc;
    w[55] = d->heads;
    w[56] = d->spt;
    w[57] = (uint16_t) cur;
    w[58] = (uint16_t) (cur >> 16);
    if (!d->cfg.no_lba) {
        w[60] = (uint16_t) d->cfg.sectors;
        w[61] = (uint16_t) (d->cfg.sectors >> 16);
    }
    for (int i = 0; i < 256; i++) {
        buf[i * 2]     = (uint8_t) w[i];
        buf[i * 2 + 1] = (uint8_t) (w[i] >> 8);
    }
}

static void
chan_command(pcard_t *p, int ch, uint8_t cmd)
{
    pcard_chan_t  *c = &p->chan[ch];
    int            n = chan_drive(c, ch);
    pcard_drive_t *d = &p->drive[n];
    int64_t        a;

    if (!d->cfg.sectors)
        return;
    if ((cmd & 0xf0) == 0x10 || (cmd & 0xf0) == 0x70)
        cmd &= 0xf0;
    c->cmd    = cmd;
    c->error  = 0;
    c->status = ST_BSY;
    c->dir    = 0;
    c->pos    = 0;
    c->left   = c->cnt ? c->cnt : 256;

    a = chan_address(d, c);
    plog(p, 1, "  drive %d cmd %02X cnt %02X sec %02X cyl %02X%02X dh %02X -> %s %lld", n, cmd, c->cnt, c->sec, c->ch, c->cl,
         c->dh, (c->dh & 0x40) ? "LBA" : "CHS", (long long) a);
    c->lba = (a < 0) ? UINT32_MAX : (uint32_t) a;
    if (cmd == 0x91) { /* the firmware reuses the drive/head register at once */
        d->heads = (uint8_t) ((c->dh & 15) + 1);
        d->spt   = c->cnt ? c->cnt : d->cfg.spt;
    }

    if (cmd == 0x30 || cmd == 0x31) { /* first DRQ comes without an interrupt */
        if (a < 0) {
            event_at(p, &c->ev, T_DRIVE_CMD);
            return;
        }
        c->dir    = 2;
        c->status = ST_DRDY | ST_DSC | ST_DRQ;
        c->ev     = 0;
        return;
    }
    event_at(p, &c->ev, T_DRIVE_CMD);
}

/* The drive finished the current step. */
static void
chan_event(pcard_t *p, int ch)
{
    pcard_chan_t  *c = &p->chan[ch];
    int            n = chan_drive(c, ch);
    pcard_drive_t *d = &p->drive[n];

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
            if (c->lba >= d->cfg.sectors) {
                chan_fail(p, ch, 0x10);
                return;
            }
            if (p->cfg.read(p->cfg.ctx, n, c->lba, c->buf)) {
                chan_fail(p, ch, 0x40);
                return;
            }
            p->n_drive_rd++;
            c->dir    = 1;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC | ST_DRQ;
            break;
        case 0x30:
        case 0x31:
            if (c->lba >= d->cfg.sectors) {
                chan_fail(p, ch, 0x10);
                return;
            }
            if (p->cfg.write(p->cfg.ctx, n, c->lba, c->buf)) {
                chan_fail(p, ch, 0x40);
                return;
            }
            p->n_drive_wr++;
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
            if (c->lba >= d->cfg.sectors || d->cfg.sectors - c->lba < c->left) {
                chan_fail(p, ch, 0x10);
                return;
            }
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x70:
            if (c->lba >= d->cfg.sectors && (c->dh & 0x40)) {
                chan_fail(p, ch, 0x10);
                return;
            }
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x90:
            c->error  = 1;
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0x91: /* the geometry was taken when the command was written */
            c->status = ST_DRDY | ST_DSC;
            break;
        case 0xec:
            identify(d, c->buf);
            c->left   = 1;
            c->dir    = 1;
            c->pos    = 0;
            c->status = ST_DRDY | ST_DSC | ST_DRQ;
            break;
        case 0x10:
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
            chan_fail(p, ch, 0x04);
            return;
    }
    chan_irq(p, ch);
}

static uint16_t
chan_data_r(pcard_t *p, int ch)
{
    pcard_chan_t *c = &p->chan[ch];
    uint16_t      v;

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
            event_at(p, &c->ev, T_DRIVE_NEXT);
        } else
            c->dir = 0;
    }
    return v;
}

static void
chan_data_w(pcard_t *p, int ch, uint16_t v)
{
    pcard_chan_t *c = &p->chan[ch];

    if (c->dir != 2 || !(c->status & ST_DRQ))
        return;
    c->buf[c->pos]     = (uint8_t) v;
    c->buf[c->pos + 1] = (uint8_t) (v >> 8);
    c->pos += 2;
    if (c->pos == 512) {
        c->status = ST_BSY;
        event_at(p, &c->ev, T_DRIVE_NEXT);
    }
}

static uint8_t
chan_in(pcard_t *p, int reg)
{
    int           ch = p->sel & 1;
    pcard_chan_t *c  = &p->chan[ch];

    if (!p->drive[ch * 2].cfg.sectors && !p->drive[ch * 2 + 1].cfg.sectors)
        return 0x7f; /* empty cable: D7 pulled low */
    if (!p->drive[chan_drive(c, ch)].cfg.sectors)
        return 0x00; /* the other drive answers for the missing one */
    switch (reg) {
        case 0:
            return (uint8_t) chan_data_r(p, ch);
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
        default:
            return c->status;
    }
}

static void
chan_out(pcard_t *p, int reg, uint8_t v)
{
    int           ch = p->sel & 1;
    pcard_chan_t *c  = &p->chan[ch];

    switch (reg) {
        case 0:
            chan_data_w(p, ch, v);
            break;
        case 1:
            c->feat = v;
            break;
        case 2:
            c->cnt = v;
            break;
        case 3:
            c->sec = v;
            break;
        case 4:
            c->cl = v;
            break;
        case 5:
            c->ch = v;
            break;
        case 6:
            c->dh = v;
            break;
        default:
            chan_command(p, ch, v);
            break;
    }
}

static void
chan_control(pcard_t *p, uint8_t v)
{
    int           ch = p->sel & 1;
    pcard_chan_t *c  = &p->chan[ch];

    if (v & 4) {
        c->status = ST_BSY;
        c->cmd    = 0;
        c->dir    = 0;
        c->ev     = 0;
        for (int i = 0; i < 2; i++) {
            p->drive[ch * 2 + i].heads = p->drive[ch * 2 + i].cfg.heads;
            p->drive[ch * 2 + i].spt   = p->drive[ch * 2 + i].cfg.spt;
        }
    } else if (c->ctl & 4)
        event_at(p, &c->ev, T_RESET);
    c->ctl = v;
}

/* ---- Drive engine ------------------------------------------------------- */

static void
drive_engine_event(pcard_t *p)
{
    int           ch = p->sel & 1;
    pcard_chan_t *c  = &p->chan[ch];
    uint32_t      a  = (uint32_t) (p->de_addr & 0xfffe) << 8;
    int           rd = (p->de_ctl & 0x20) != 0;

    p->de_ev = 0;
    if (!(c->status & ST_DRQ) || c->dir != (rd ? 1 : 2)) {
        event_at(p, &p->de_ev, US(20)); /* wait for the drive */
        return;
    }
    for (int i = 0; i < 512; i += 2) {
        if (rd)
            engine_ww(p, a + (uint32_t) i, chan_data_r(p, ch));
        else
            chan_data_w(p, ch, engine_rw(p, a + (uint32_t) i));
    }
    p->de_active = 0;
    irq_raise(p, PSRC_DRIVE_XFER);
}

/* ---- EEPROM (93C46, 64 x 16) -------------------------------------------- */

static void
eeprom_lines(pcard_t *p, uint8_t v)
{
    int cs = v & 1;
    int di = (v >> 1) & 1;
    int sk = (v >> 2) & 1;

    if (!cs) {
        if (p->ee_cs && p->ee_dirty && p->cfg.eeprom_changed)
            p->cfg.eeprom_changed(p->cfg.ctx, p->ee);
        if (p->ee_cs)
            p->ee_dirty = 0;
        p->ee_state = 0;
        p->ee_do    = 1; /* ready: writes take no time here */
    } else if (sk && !p->ee_sk) {
        switch (p->ee_state) {
            case 0: /* waiting for the start bit */
                if (di) {
                    p->ee_state = 1;
                    p->ee_bits  = 0;
                    p->ee_shift = 0;
                }
                break;
            case 1: /* 2 opcode + 6 address bits */
                p->ee_shift = (p->ee_shift << 1) | (uint32_t) di;
                if (++p->ee_bits < 8)
                    break;
                p->ee_bits = 0;
                switch (p->ee_shift >> 6) {
                    case 2: /* READ: a dummy 0, then the data */
                        p->ee_shift = p->ee[p->ee_shift & 63];
                        p->ee_do    = 0;
                        p->ee_state = 2;
                        break;
                    case 1: /* WRITE */
                        p->ee_shift = (p->ee_shift & 63) << 16;
                        p->ee_state = 3;
                        break;
                    case 3: /* ERASE */
                        if (p->ee_wen) {
                            p->ee[p->ee_shift & 63] = 0xffff;
                            p->ee_dirty             = 1;
                        }
                        p->ee_state = 4;
                        break;
                    default:
                        if ((p->ee_shift >> 4) == 3)
                            p->ee_wen = 1;
                        else if ((p->ee_shift >> 4) == 0)
                            p->ee_wen = 0;
                        p->ee_state = 4;
                        break;
                }
                break;
            case 2:
                p->ee_do = (p->ee_shift >> 15) & 1;
                p->ee_shift <<= 1;
                break;
            case 3:
                p->ee_shift = (p->ee_shift & 0xffff0000) | (((p->ee_shift & 0x7fff) << 1) | (uint32_t) di);
                if (++p->ee_bits == 16) {
                    if (p->ee_wen) {
                        p->ee[p->ee_shift >> 16] = (uint16_t) p->ee_shift;
                        p->ee_dirty              = 1;
                    }
                    p->ee_state = 4;
                }
                break;
            default:
                break;
        }
    }
    p->ee_cs = (uint8_t) cs;
    p->ee_sk = (uint8_t) sk;
}

/* ---- Configuration ------------------------------------------------------ */

static void
set_rom_select(pcard_t *p, uint8_t v)
{
    uint16_t seg;

    v &= 7;
    seg = (v < 2) ? 0xdc00 : (uint16_t) (0xc800 + (v - 2) * 0x400);
    if (seg == p->rom_segment)
        return;
    p->rom_segment = seg;
    plog(p, 1, "option ROM at %04X", seg);
    if (p->cfg.rom_seg)
        p->cfg.rom_seg(p->cfg.ctx, seg);
}

static void
set_irq_select(pcard_t *p, uint8_t v)
{
    int irq = !(v & 1) ? 12 : !(v & 4) ? 15 : 14;

    if (irq != p->irq_num) {
        plog(p, 1, "host IRQ %d", irq);
        if (p->cfg.host_irq)
            p->cfg.host_irq(p->cfg.ctx, p->irq_num, 0);
        p->irq_num = irq;
    }
}

/* ---- Card ports --------------------------------------------------------- */

static uint16_t
port_in(pcard_t *p, uint16_t port, int w)
{
    uint16_t v;

    switch (port) {
        case 0x02:
            return (uint16_t) ((p->cfg.strap & 0xc0) | (p->blocked << 13) | (!p->in_service << 14));
        case 0x04:
            return p->dram_cfg;
        case 0x06:
            return p->de_ctl;
        case 0x0a:
            return p->de_active ? 0x0100 : 0;
        case 0x0c:
            p->blocked = 0;
            irq_update(p);
            return 0;
        case 0x14:
            v = p->pend;
            p->pend &= w ? 0 : 0xff00;
            irq_update(p);
            return v;
        case 0x16:
            return p->mask;
        case 0x1a:
            return (uint16_t) ((p->hctl & 4) | (p->hirq ? 0x10 : 0) | (p->he_mode ? 0 : 0x40));
        case 0x1c:
            return p->drdy;
        case 0x20:
            return p->herr;
        case 0x22:
        case 0x24:
        case 0x26:
        case 0x28:
        case 0x2a:
        case 0x2c:
        case 0x2e:
            return p->hreg[(port - 0x20) >> 1];
        case 0x3e:
        case 0x76:
            return p->he_next;
        case 0x40:
            if (w)
                return chan_data_r(p, p->sel & 1);
            /* fallthrough */
        case 0x42:
        case 0x44:
        case 0x46:
        case 0x48:
        case 0x4a:
        case 0x4c:
        case 0x4e:
            return chan_in(p, (port >> 1) & 7);
        case 0x50: /* data out: bit 3 on the VL-2, bit 15 on the older boards */
            return (uint16_t) (0x20 | (p->ee_do << 3) | (p->ee_do << 15));
        case 0x52:
            return p->reg52;
        case 0x54:
            return p->reg54;
        case 0x56:
            return p->reg56;
        case 0x58:
            return p->reg58;
        case 0x70:
            return p->sel;
        default:
            return 0xffff;
    }
}

static void
port_out(pcard_t *p, uint16_t port, uint16_t v, int w)
{
    switch (port) {
        case 0x00:
            if ((v & 1) != p->led)
                p->n_led++;
            p->led = v & 1;
            break;
        case 0x04:
            p->dram_cfg = v;
            break;
        case 0x06:
            if ((v & 0x10) && !(p->de_ctl & 0x10)) {
                p->de_active = 1;
                p->de_ctl    = (uint8_t) v;
                event_at(p, &p->de_ev, T_ENGINE);
            }
            p->de_ctl = (uint8_t) v;
            break;
        case 0x08:
            p->bank = (uint8_t) v;
            break;
        case 0x0c:
            p->blocked = 1;
            irq_update(p);
            break;
        case 0x0e:
            p->in_service = 0;
            irq_update(p);
            break;
        case 0x16:
            p->mask = v & 0x1ff;
            irq_update(p);
            break;
        case 0x18:
            host_engine_start(p, (uint8_t) v);
            break;
        case 0x1a:
            p->hstat = (uint8_t) v;
            if (v & 0x10)
                host_irq(p, 1);
            break;
        case 0x1c:
            p->drdy = (uint8_t) v;
            break;
        case 0x20:
            p->herr = (uint8_t) v;
            break;
        case 0x22:
        case 0x24:
        case 0x26:
        case 0x28:
        case 0x2a:
        case 0x2c:
        case 0x2e:
            p->hreg[(port - 0x20) >> 1] = (uint8_t) v;
            break;
        case 0x30:
            p->de_addr = v;
            break;
        case 0x38:
            p->he_addr = v;
            break;
        case 0x3a:
            p->he_next = v;
            break;
        case 0x40:
            if (w) {
                chan_data_w(p, p->sel & 1, v);
                break;
            }
            /* fallthrough */
        case 0x42:
        case 0x44:
        case 0x46:
        case 0x48:
        case 0x4a:
        case 0x4c:
        case 0x4e:
            chan_out(p, (port >> 1) & 7, (uint8_t) v);
            break;
        case 0x50:
            eeprom_lines(p, (uint8_t) v);
            if (w && (v >> 8)) /* older boards: ROM address in the high byte */
                set_rom_select(p, (uint8_t) (v >> 8));
            break;
        case 0x52:
            p->reg52 = (uint8_t) v;
            set_rom_select(p, (uint8_t) v);
            break;
        case 0x54:
            p->reg54 = (uint8_t) v;
            set_irq_select(p, (uint8_t) v);
            break;
        case 0x56:
            p->reg56 = (uint8_t) v;
            break;
        case 0x58:
            p->reg58 = (uint8_t) v;
            break;
        case 0x6c:
            chan_control(p, (uint8_t) v);
            break;
        case 0x70:
            p->sel = (uint8_t) v;
            break;
        default:
            break;
    }
}

static void
port_log(pcard_t *p, const char *what, uint16_t port, uint16_t v, int w)
{
    if (p->cfg.log_level >= 2 && port != 0x50 && !(port == 0x0c && p->cpu.op_ip < 0x2fb))
        plog(p, 2, "%04X:%04X %s %02X %s%04X", p->cpu.s[C186_CS], p->cpu.op_ip, what, port, w ? "w" : "b", v);
}

static uint8_t
io_inb(void *ctx, uint16_t port)
{
    uint8_t v = (uint8_t) port_in(ctx, port, 0);

    port_log(ctx, "in ", port, v, 0);
    return v;
}

static uint16_t
io_inw(void *ctx, uint16_t port)
{
    uint16_t v = port_in(ctx, port, 1);

    port_log(ctx, "in ", port, v, 1);
    return v;
}

static void
io_outb(void *ctx, uint16_t port, uint8_t v)
{
    port_log(ctx, "out", port, v, 0);
    port_out(ctx, port, v, 0);
}

static void
io_outw(void *ctx, uint16_t port, uint16_t v)
{
    port_log(ctx, "out", port, v, 1);
    port_out(ctx, port, v, 1);
}

/* ---- Running ------------------------------------------------------------ */

static void
events(pcard_t *p)
{
    if (p->tick_ev <= p->now) {
        p->tick_ev += US(PCARD_TICK_MS * 1000);
        irq_raise(p, PSRC_TICK);
    }
    if (p->de_ev && p->de_ev <= p->now)
        drive_engine_event(p);
    for (int i = 0; i < 2; i++)
        if (p->chan[i].ev && p->chan[i].ev <= p->now)
            chan_event(p, i);
}

static uint64_t
next_event(const pcard_t *p, uint64_t end)
{
    if (p->tick_ev < end)
        end = p->tick_ev;
    if (p->de_ev && p->de_ev < end)
        end = p->de_ev;
    for (int i = 0; i < 2; i++)
        if (p->chan[i].ev && p->chan[i].ev < end)
            end = p->chan[i].ev;
    return end;
}

void
pcard_run(pcard_t *p, uint32_t clocks)
{
    uint64_t end = p->now + clocks;

    while (p->now < end) {
        p->slice_end = next_event(p, end);
        if (p->slice_end > p->now) {
            if (p->cpu.stop) {
                p->now = p->slice_end;
            } else {
                p->running    = 1;
                p->cpu.cycles = (int32_t) (p->slice_end - p->now);
                while (p->cpu.cycles > 0) {
                    if (p->cfg.log_level >= 3)
                        plog(p, 3, "%04X ax %04X bx %04X cx %04X dx %04X si %04X di %04X bp %04X es %04X", p->cpu.ip, p->cpu.r[C186_AX],
                             p->cpu.r[C186_BX], p->cpu.r[C186_CX], p->cpu.r[C186_DX], p->cpu.r[C186_SI], p->cpu.r[C186_DI],
                             p->cpu.r[C186_BP], p->cpu.s[C186_ES]);
                    cpu186_step(&p->cpu);
                    if (p->cpu.s[C186_CS] != 0xf800 && !p->cpu.stop && p->cpu.s[C186_CS] != 0xffff)
                        p->cpu.stop = C186_WILD;
                    if (p->cpu.stop) {
                        char line[256];

                        pcard_describe(p, line, sizeof(line));
                        plog(p, 0, "CARD CPU STOPPED: %s", line);
                        break;
                    }
                }
                p->now     = p->cpu.stop ? p->slice_end : cur_time(p);
                p->running = 0;
            }
        }
        events(p);
    }
}

void
pcard_describe(pcard_t *p, char *buf, int len)
{
    static const char *why[] = { "running", "bad opcode", "divide error", "halted", "left the ROM" };
    const cpu186_t    *c     = &p->cpu;

    snprintf(buf, (size_t) len,
             "%s at %04X:%04X (from %04X) AX=%04X BX=%04X CX=%04X DX=%04X SI=%04X DI=%04X BP=%04X SP=%04X DS=%04X ES=%04X "
             "| pend %03X blocked %d svc %d hstat %02X host %02X engine %d",
             why[c->stop], c->s[C186_CS], c->ip, c->op_ip, c->r[C186_AX], c->r[C186_BX], c->r[C186_CX], c->r[C186_DX],
             c->r[C186_SI], c->r[C186_DI], c->r[C186_BP], c->r[C186_SP], c->s[C186_DS], c->s[C186_ES], p->pend, p->blocked,
             p->in_service, p->hstat, host_status(p), p->he_mode);
}

void
pcard_reset(pcard_t *p)
{
    cpu186_reset(&p->cpu);
    p->pend = p->mask = 0;
    p->blocked        = 1;
    p->in_service     = 0;
    p->tick_ev        = p->now + US(PCARD_TICK_MS * 1000);
    p->dram_cfg       = 0xf879;
    p->bank           = 4;
    memset(p->hreg, 0, sizeof(p->hreg));
    memset(p->hseq, 0xff, sizeof(p->hseq));
    p->herr       = 0;
    p->hstat      = 0x80;
    p->hctl       = 0;
    p->drdy       = 0;
    p->htime_open = 0;
    p->he_mode = p->de_active = p->de_ctl = 0;
    p->de_ev                              = 0;
    p->sel = p->led = 0;
    p->ee_cs = p->ee_sk = p->ee_state = p->ee_wen = 0;
    p->ee_do                                      = 1;
    host_irq(p, 0);
    p->irq_num     = 14;
    p->rom_segment = 0;
    set_rom_select(p, 7);
    for (int i = 0; i < PCARD_DRIVES; i++) {
        p->drive[i].cfg   = p->cfg.drive[i];
        p->drive[i].heads = p->drive[i].cfg.heads;
        p->drive[i].spt   = p->drive[i].cfg.spt;
    }
    for (int i = 0; i < 2; i++) {
        memset(&p->chan[i], 0, sizeof(pcard_chan_t));
        p->chan[i].status = ST_BSY;
        p->chan[i].ev     = p->now + T_RESET;
    }
}

pcard_t *
pcard_new(const pcard_cfg_t *cfg)
{
    pcard_t *p = calloc(1, sizeof(pcard_t));

    if (!p)
        return NULL;
    p->cfg      = *cfg;
    p->ram_size = cfg->simm[0] + cfg->simm[1];
    p->ram      = calloc(1, p->ram_size + 2);
    if (!p->ram) {
        free(p);
        return NULL;
    }
    memcpy(p->rom, cfg->fw, sizeof(p->rom));
    memcpy(p->ee, cfg->eeprom, sizeof(p->ee));

    p->cpu.ctx       = p;
    p->cpu.rb        = mem_rb;
    p->cpu.rw        = mem_rw;
    p->cpu.wb        = mem_wb;
    p->cpu.ww        = mem_ww;
    p->cpu.inb       = io_inb;
    p->cpu.inw       = io_inw;
    p->cpu.outb      = io_outb;
    p->cpu.outw      = io_outw;
    p->cpu.nmi_taken = nmi_taken;
    p->cpu.stop_div  = 1;
    pcard_reset(p);
    return p;
}

void
pcard_free(pcard_t *p)
{
    if (p) {
        free(p->ram);
        free(p);
    }
}
