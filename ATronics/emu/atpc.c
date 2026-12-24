/*
 * atpc: the PC's side of the ATronics card. A second CPU runs the card's option ROM
 * (start-up and setup) and then INT 13h, all against the emulated card. Made from tkpc.c.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "acard.h"

typedef struct node {
    struct node *next;
    uint64_t     key;
    uint8_t      data[512];
} node_t;
typedef struct {
    node_t *h[65536];
} store_t;
static store_t disk, shadow; /* shadow is by BIOS drive */

static node_t *
st_find(store_t *s, uint64_t key, int add)
{
    node_t **p = &s->h[(key ^ (key >> 16) ^ (key >> 32) * 77) & 0xffff];

    for (; *p; p = &(*p)->next)
        if ((*p)->key == key)
            return *p;
    if (!add)
        return NULL;
    *p        = calloc(1, sizeof(node_t));
    (*p)->key = key;
    return *p;
}

static acard_t *card;
static cpu186_t pc;
static uint8_t  mem[0x110000];
static uint64_t pc_ps, tick_ps, card_ps; /* picoseconds */
static uint8_t  pic1 = 0, pic2 = 0, irq0, irq14, irq_line14, done;
static int      errors, loglev, screen, ps_clk = 30000, npost, reboot, ints13, irq_hits;
static uint32_t irqbit = 0x40;
static uint16_t io = 0x1f0, seg = 0xc800, keys[64];
static int      late_keys, zero_stack, trace_cmd, trace_n = 1;
static uint16_t bp_ip[8];
static int      nbp;
static int      nkeys, nkeys0, npost_keys, keypos, steps; /* nkeys0: how many there were at the start */
static uint8_t  wkey[64]; /* +key: only when the program waits for one */
static uint64_t key_due; /* when the next key comes */

static int
cb_read(void *ctx, int drive, uint32_t lba, uint8_t *buf)
{
    (void) ctx;
    node_t *n = st_find(&disk, ((uint64_t) drive << 32) | lba, 0);
    if (n)
        memcpy(buf, n->data, 512);
    else
        for (int i = 0; i < 512; i += 8) {
            uint32_t v[2] = { lba, 0xd0000000u | (uint32_t) (drive << 16) | (uint32_t) i };
            memcpy(buf + i, v, 8);
        }
    return 0;
}
static int
cb_write(void *ctx, int drive, uint32_t lba, const uint8_t *buf)
{
    (void) ctx;
    memcpy(st_find(&disk, ((uint64_t) drive << 32) | lba, 1)->data, buf, 512);
    return 0;
}
static void
cb_irq(void *ctx, int level)
{
    (void) ctx;
    if (level && !irq_line14)
        irq14 = 1;
    if (!level)
        irq14 = 0;
    irq_line14 = (uint8_t) level;
}
static void
cb_log(void *ctx, int level, const char *line)
{
    (void) ctx;
    if (level <= loglev)
        printf("[%9.3f ms] %s\n", (double) card->now / (ACARD_HZ / 1000), line);
}

static void
fail(const char *fmt, ...)
{
    va_list ap;
    if (++errors > 15)
        return;
    printf("  FAIL: ");
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    printf("\n");
}

/* ---- The PC ------------------------------------------------------------- */

static void
sync_card(void)
{
    if (pc_ps > card_ps) {
        uint64_t clk = (pc_ps - card_ps) / (1000000000000ull / ACARD_HZ);
        while (clk) {
            uint32_t n = clk > 1000000 ? 1000000 : (uint32_t) clk;
            acard_run(card, n);
            clk -= n;
            card_ps += (uint64_t) n * (1000000000000ull / ACARD_HZ);
        }
    }
}

static uint8_t
m_rb(void *c, uint32_t a)
{
    (void) c;
    return mem[a & 0xfffff];
}
static void
m_wb(void *c, uint32_t a, uint8_t v)
{
    (void) c;
    a &= 0xfffff;
    if (a >= 0xa0000 && !(a >= 0xb8000 && a < 0xb8fa0))
        return;
    mem[a] = v;
}
static uint16_t
m_rw(void *c, uint32_t a)
{
    return (uint16_t) (m_rb(c, a) | m_rb(c, a + 1) << 8);
}
static void
m_ww(void *c, uint32_t a, uint16_t v)
{
    m_wb(c, a, (uint8_t) v);
    m_wb(c, a + 1, (uint8_t) (v >> 8));
}

static void
show(void)
{
    static const char *const box = "|+++++++++++++++++++++++++++++++++++++++++-++++#_####";
    for (int y = 0; y < 25; y++) {
        char l[81];
        for (int x = 0; x < 80; x++) {
            uint8_t c = mem[0xb8000 + y * 160 + x * 2], at = mem[0xb8001 + y * 160 + x * 2];
            (void) at;
            l[x] = c < 32 ? ' ' : c < 127 ? (char) c : c == 205 || c == 196 ? '-' : c >= 179 && c < 224 ? box[(c - 179) % 50] : '.';
        }
        l[80] = 0;
        int n = 80;
        while (n && l[n - 1] == ' ')
            l[--n] = 0;
        if (n)
            printf("    %2d %s\n", y, l);
    }
}

static uint8_t
io_in(void *c, uint16_t p)
{
    (void) c;
    pc_ps += 500000;
    if (p >= io && p < io + 8) {
        sync_card();
        return acard_inb(card, p - io);
    }
    if (p == io + 0x206) {
        sync_card();
        return acard_inb(card, 8);
    }
    if (p == 0x61) /* bit 4 changes every 15 us */
        return (uint8_t) (pc_ps / 15000000 & 1) << 4;
    if (p == 0x21)
        return pic1;
    if (p == 0xa1)
        return pic2;
    return 0xff;
}
static uint16_t
io_inw(void *c, uint16_t p)
{
    if (p == io) {
        static uint32_t v;
        if (pc.wide == 2)
            return (uint16_t) (v >> 16);
        pc_ps += 400000;
        sync_card();
        if (!pc.wide)
            return acard_inw(card);
        v = acard_ind(card);
        return (uint16_t) v;
    }
    return (uint16_t) (io_in(c, p) | io_in(c, (uint16_t) (p + 1)) << 8);
}

#define AX pc.r[C186_AX]
#define BX pc.r[C186_BX]
#define CX pc.r[C186_CX]
#define DX pc.r[C186_DX]
static void
flag(uint16_t bits, int on)
{
    uint32_t a = ((uint32_t) pc.s[C186_SS] << 4) + (uint16_t) (pc.r[C186_SP] + 4);
    uint16_t f = m_rw(NULL, a);
    m_ww(NULL, a, (uint16_t) (on ? f | bits : f & ~bits));
}

static void
service(uint8_t p, uint8_t v)
{
    switch (p) {
        case 0xe0: /* INT 10h */
            if ((AX >> 8) == 0x0e && screen)
                putchar(v);
            if ((AX >> 8) == 15)
                AX = 0x5003, BX &= 0xff;
            if ((AX >> 8) == 3)
                DX = 0;
            break;
        case 0xe1: /* INT 16h */
            if ((AX >> 8) == 1) {
                flag(0x40, !(keypos < nkeys && pc_ps > key_due && !wkey[keypos]));
                if (keypos < nkeys && pc_ps > key_due && !wkey[keypos])
                    AX = keys[keypos];
            } else if (keypos < nkeys)
                {
                if (pc_ps < key_due && !wkey[keypos]) {
                    pc_ps = key_due;
                    sync_card();
                }
                AX = keys[keypos++], key_due = pc_ps + (keypos == 1 ? 2000000000000ull : 300000000000ull);
                if (steps)
                    show();
            }
            else if (!nkeys0 && !npost_keys++)
                AX = 0x1c0d; /* "press any key" with blank settings */
            else {
                printf("  (waits for a key at %04X:%04X)\n", m_rw(NULL, ((uint32_t) pc.s[C186_SS] << 4) + pc.r[C186_SP] + 2),
                       m_rw(NULL, ((uint32_t) pc.s[C186_SS] << 4) + pc.r[C186_SP]));
                show();
                done = 2;
            }
            break;
        case 0xe2: /* the PC's own INT 13h */
            ints13++;
            AX = 0x0100;
            flag(1, 1);
            break;
        case 0xe3: /* INT 40h */
            flag(0x200, 1);
            AX &= 0xff;
            flag(1, 0);
            break;
        case 0xef:
            done = 1;
            break;
    }
}

static void
io_out(void *c, uint16_t p, uint8_t v)
{
    (void) c;
    pc_ps += 500000;
    if (p >= io && p < io + 8) {
        sync_card();
        if (trace_cmd && p == io + 7 && v == trace_cmd && !--trace_n) /* -T: full trace from this command on; -t: from the n-th one */
            card->cfg.log_level = loglev = 3;
        acard_outb(card, p - io, v);
    } else if (p == io + 0x206) {
        sync_card();
        acard_outb(card, 8, v);
    } else if (p == 0x21)
        pic1 = v;
    else if (p == 0xa1)
        pic2 = v;
    else if (p >= 0xe0 && p <= 0xef)
        service((uint8_t) p, v);
}
static void
io_outw(void *c, uint16_t p, uint16_t v)
{
    if (p == io) {
        static uint16_t lo;
        if (pc.wide == 1) {
            lo = v;
            return;
        }
        pc_ps += 400000;
        sync_card();
        if (pc.wide)
            acard_outd(card, lo | (uint32_t) v << 16);
        else
            acard_outw(card, v);
        return;
    }
    io_out(c, p, (uint8_t) v);
    io_out(c, (uint16_t) (p + 1), (uint8_t) (v >> 8));
}

static int
intack(void *c)
{
    (void) c;
    if (irq0) {
        irq0 = 0;
        return 8;
    }
    irq14 = 0;
    irq_hits++;
    return 0x76;
}

/* Run until the program ends; 0 = it did not within the time. */
static int
go(double max_ms)
{
    uint64_t end = pc_ps + (uint64_t) (max_ms * 1e9);

    done = 0;
    while (!done && pc_ps < end) {
        if (pc_ps >= tick_ps) {
            tick_ps += 54925000000ull;
            irq0 = 1;
        }
        pc.irq_line = (irq0 && !(pic1 & 1)) || (irq14 && !(pic1 & 4) && !(pic2 & irqbit));
        if (m_rw(NULL, ((uint32_t) pc.s[C186_CS] << 4) + pc.ip) == 0xfeeb) { /* "restart the computer" */
            reboot = 1;
            return 1;
        }
        if (pc.s[C186_CS] == 0xffff && pc.ip == 0) {
            reboot = 1;
            return 1;
        }
        for (int i = 0; i < nbp; i++)
            if (pc.ip == bp_ip[i]) { /* -B: show registers and the drive tables */
                printf("  at %04X:%04X AX %04X BX %04X CX %04X DX %04X SI %04X DI %04X BP %04X\n", pc.s[C186_CS], pc.ip, AX, BX, CX, DX, pc.r[C186_SI], pc.r[C186_DI], pc.r[C186_BP]);
                for (int j = 0xa0d; j < 0xa65; j++)
                    printf("%s%02X", j == 0xa0d || j == 0xa21 || j == 0xa2e || j == 0xa4f ? "\n    " : " ", mem[0x60000 + j]);
                printf("\n");
            }
        pc.cycles = 200;
        cpu186_step(&pc);
        pc_ps += (uint64_t) (200 - pc.cycles) * (uint64_t) ps_clk;
        if (pc_ps - card_ps > 20000000 && pc_ps > card_ps)
            sync_card();
        if (pc.stop) {
            printf("  PC CPU stopped (%d) at %04X:%04X\n", pc.stop, pc.s[C186_CS], pc.op_ip);
            errors++;
            return 0;
        }
        if (card->cpu.stop) {
            printf("  card CPU stopped\n");
            errors++;
            return 0;
        }
    }
    if (done == 1)
        return 1;
    if (!done)
        printf("  the PC still runs after %.0f ms, at %04X:%04X\n", max_ms, pc.s[C186_CS], pc.ip);
    return 0;
}

static void
pc_power(int is386, int hds)
{
    static const uint8_t code[] = { 0xcf };
    static const uint8_t tick[] = { 0x50, 0x1e, 0xb8, 0x40, 0, 0x8e, 0xd8, 0xff, 6, 0x6c, 0, 0x75, 4, 0xff, 6, 0x6e, 0, 0xcd, 0x1c, 0xb0, 0x20, 0xe6, 0x20, 0x1f, 0x58, 0xcf };
    static const struct { uint8_t vec, port; } svc[] = { { 0x10, 0xe0 }, { 0x16, 0xe1 }, { 0x13, 0xe2 }, { 0x40, 0xe3 } };

    memset(mem, 0, sizeof(mem));
    memset(mem + 0x6000, zero_stack ? 0 : 0xa5, 0x1000); /* what other programs left on the stack */
    memset(&pc, 0, sizeof(pc));
    pc.rb = m_rb, pc.rw = m_rw, pc.wb = m_wb, pc.ww = m_ww;
    pc.inb = io_in, pc.inw = io_inw, pc.outb = io_out, pc.outw = io_outw, pc.intack = intack;
    cpu186_reset(&pc);
    pc.intr = 1, pc.ud = 1, pc.is386 = (uint8_t) is386;
    memcpy(mem + 0xf0000, code, 1);
    memcpy(mem + 0xf0100, tick, sizeof(tick));
    memcpy(mem + 0xf0140, "\x50\xb0\x20\xe6\xa0\xe6\x20\x58\xcf", 9);
    for (int i = 0; i < 256; i++)
        m_ww(NULL, (uint32_t) i * 4 + 2, 0xf000);
    m_ww(NULL, 8 * 4, 0x100);
    m_ww(NULL, 0x76 * 4, 0x140);
    for (unsigned i = 0; i < 4; i++) {
        uint8_t *q = mem + 0xf0200 + i * 16;
        q[0] = 0xe6, q[1] = svc[i].port, q[2] = 0xcf;
        m_ww(NULL, svc[i].vec * 4u, (uint16_t) (0x200 + i * 16));
    }
    memcpy(mem + 0xf0300, "\xe6\xef\xf4", 3);
    mem[0x449] = 3, mem[0x44a] = 80, m_ww(NULL, 0x463, 0x3d4), mem[0x484] = 24, mem[0x410] = 0x21;
    mem[0x475] = (uint8_t) hds;
    m_ww(NULL, 0x413, 640);
    pic1 = 0xb8, pic2 = 0xff & ~0x40;
    irq0 = irq14 = 0;
    pc_ps = card_ps = 0;
    tick_ps = 1000000;
    reboot = 0;
    keypos = 0, key_due = 1000000000000ull;
}

/* The option ROM, as the PC's start-up code calls it */
static int
post(const uint8_t *img)
{
    npost++;
    memcpy(mem + (seg << 4), img, 0x4000);
    pc.s[C186_SS] = 0, pc.r[C186_SP] = 0x7000;
    pc.r[C186_SP] -= 4;
    m_ww(NULL, pc.r[C186_SP], 0x300);
    m_ww(NULL, pc.r[C186_SP] + 2u, 0xf000);
    pc.s[C186_CS] = seg, pc.ip = 3;
    pc.s[C186_DS] = 0x40, pc.s[C186_ES] = 0;
    pc.iff = 1;
    return go(200000);
}

static uint8_t st_ah, st_cf;
static uint8_t *const buf = mem + 0x20000; /* 64 KB at 2000:0 */
static int
int13(uint16_t ax, uint16_t bx, uint16_t cx, uint16_t dx)
{
    uint16_t sp;

    memcpy(mem + 0x600, "\xcd\x13\xe6\xef\xf4", 5);
    AX = ax, BX = bx, CX = cx, DX = dx;
    pc.s[C186_SS] = 0, sp = pc.r[C186_SP] = 0x7000;
    pc.s[C186_CS] = 0, pc.ip = 0x600, pc.iff = 1, pc.df = 0, pc.cf = 0;
    if (!go(60000)) {
        fail("INT 13h AX=%04X hangs", ax);
        printf("Result: FAILED\n");
        exit(1);
    }
    if (pc.r[C186_SP] != sp || !pc.iff)
        fail("INT 13h AX=%04X: SP %04X, IF %d", ax, pc.r[C186_SP], pc.iff);
    st_ah = (uint8_t) (AX >> 8);
    st_cf = pc.cf;
    return !st_cf;
}

/* AH=42h etc.: the packet at 0:0700h */
static int
edd(uint8_t fn, uint8_t dl, uint32_t lba, uint16_t count, uint16_t off, uint16_t sg)
{
    uint16_t p[8] = { 16, count, off, sg, (uint16_t) lba, (uint16_t) (lba >> 16), 0, 0 };

    memcpy(mem + 0x700, p, 16);
    pc.s[C186_DS] = 0, pc.r[C186_SI] = 0x700;
    return int13((uint16_t) (fn << 8), 0, 0, dl);
}

static uint32_t rng = 1;
static uint32_t
rnd(uint32_t n)
{
    rng ^= rng << 13, rng ^= rng >> 17, rng ^= rng << 5;
    return n ? rng % n : 0;
}

typedef struct {
    uint32_t c, h, s, total;
    int      edd;
} drv_t;
static drv_t dv[4];
static int   ndv, first;
static uint32_t link_at[2]; /* sectors of the first of two linked drives */

/* A setup command, as the BIOS sends them. Returns 1 if the card reports an error. */
static int
setup_cmd(uint8_t c, uint8_t a)
{
    const uint8_t r[7] = { a, 0, 0, 0, 0, 0xa0, c };
    for (int i = 0; i < 7; i++)
        acard_outb(card, i + 1, r[i]);
    for (int i = 0; i < 20000 && (acard_run(card, 2000), acard_inb(card, 8) & 0x80); i++)
        ;
    return acard_inb(card, 7) & 1;
}

static void
want(int d, uint32_t lba, uint8_t *b, int fresh)
{
    node_t *n = st_find(&shadow, ((uint64_t) d << 32) | lba, 0);
    if (n)
        memcpy(b, n->data, 512);
    else if (fresh)
        b[0] = 1, b[1] = 0; /* not known by drive number: only the address is checked */
}

static void
verify(int d, uint32_t lba, int count, const uint8_t *b, const char *how)
{
    for (int i = 0; i < count; i++) {
        node_t  *n = st_find(&shadow, ((uint64_t) d << 32) | (lba + (uint32_t) i), 0);
        uint32_t v[2];
        memcpy(v, b + i * 512, 8);
        if (n ? memcmp(n->data, b + i * 512, 512) != 0 : (link_at[d & 1] && lba + (uint32_t) i >= link_at[d & 1] ? v[0] != lba + (uint32_t) i - link_at[d & 1] || v[1] != (d ? 0xd0030000 : 0xd0010000) : v[0] != lba + (uint32_t) i || (v[1] & 0xf000ffff) != 0xd0000000)) {
            fail("%s drive %02X sector %u (%d of %d): got %08X %08X%s", how, first + d, lba + (uint32_t) i, i + 1, count, v[0], v[1], n ? " (written before)" : "");
            return;
        }
    }
}

static void
drives(int quiet)
{
    first = 0x80;
    ndv   = 0;
    for (int dl = 0x80; dl < 0x84; dl++) {
        drv_t   *v = &dv[ndv];
        uint16_t p[13] = { 26 };

        ints13 = 0;
        if (!int13(0x0800, 0, 0, (uint16_t) dl) || ints13) {
            if (ints13)
                first = dl + 1;
            continue;
        }
        v->c = (uint32_t) ((CX >> 8) | (CX & 0xc0) << 2) + 1;
        v->h = (uint32_t) (DX >> 8) + 1;
        v->s = CX & 63;
        int13(0x1500, 0, 0, (uint16_t) dl);
        uint32_t t15 = (uint32_t) CX << 16 | DX, a15 = AX;
        int13(0x4100, 0x55aa, 0, (uint16_t) dl);
        v->edd   = !st_cf && BX == 0xaa55;
        v->total = v->c * v->h * v->s;
        if (v->edd) {
            uint32_t q[6];
            memcpy(mem + 0x740, p, 26);
            pc.s[C186_DS] = 0, pc.r[C186_SI] = 0x740;
            if (!int13(0x4800, 0, 0, (uint16_t) dl))
                fail("AH=48h drive %02X: %02X", dl, st_ah);
            memcpy(q, mem + 0x744, 24);
            v->total = q[3];
            if (!quiet)
                printf("  drive %02X: BIOS %u/%u/%u, AH=15h %04X %u, AH=48h %u/%u/%u %u sectors\n", dl, v->c, v->h, v->s, a15, t15, q[0], q[1], q[2], q[3]);
            if (q[4] || m_rw(NULL, 0x740 + 24) != 512)
                fail("AH=48h block");
        } else if (!quiet)
            printf("  drive %02X: BIOS %u/%u/%u, AH=15h %04X %u, no extensions\n", dl, v->c, v->h, v->s, a15, t15);
        ndv++;
    }
}

static void
io_test(int ops)
{
    uint32_t stamp = 0xa5000000;

    for (int k = 0; k < ops && errors < 10; k++) {
        int      d = (int) rnd((uint32_t) ndv), x = dv[d].edd && (rnd(3) != 0), wr = (int) rnd(5) < 2, n = 1 + (int) rnd(rnd(4) ? 12 : 127);
        uint32_t chs = dv[d].c * dv[d].h * dv[d].s, lim = x ? dv[d].total : chs, lba;
        uint16_t sg = (uint16_t) (0x2000 + (x ? 0x10 * rnd(16) : 0)), off = (uint16_t) (rnd(2) ? rnd(0x200) * 2 : 0);
        uint8_t  dl = (uint8_t) (first + d);

        switch (rnd(4)) {
            case 0:
                lba = lim - (uint32_t) n - rnd(20);
                break;
            case 1:
                lba = (1u << (16 + rnd(12))) - rnd(60);
                break;
            case 2:
                lba = rnd(3000);
                break;
            default:
                lba = rnd(lim);
        }
        if (lba >= lim || lba + (uint32_t) n > lim)
            lba = rnd(lim - (uint32_t) n);
        uint8_t *b = mem + ((uint32_t) sg << 4) + off;
        if (wr)
            for (int i = 0; i < n; i++) {
                stamp++;
                for (int j = 0; j < 512; j += 8) {
                    uint32_t v[2] = { lba + (uint32_t) i, stamp + (uint32_t) (j << 20) };
                    memcpy(b + i * 512 + j, v, 8);
                }
                memcpy(st_find(&shadow, ((uint64_t) d << 32) | (lba + (uint32_t) i), 1)->data, b + i * 512, 512);
            }
        else
            memset(b, 0xee, (size_t) n * 512);
        b[n * 512] = 0x5c;
        int ok;
        if (x)
            ok = edd(wr ? 0x43 : 0x42, dl, lba, (uint16_t) n, off, sg);
        else {
            uint32_t t = lba / dv[d].s, cy = t / dv[d].h;
            pc.s[C186_ES] = sg;
            ok = int13((uint16_t) ((wr ? 0x300 : 0x200) | n), off, (uint16_t) ((cy & 0xff) << 8 | (cy >> 2 & 0xc0) | (lba % dv[d].s + 1)), (uint16_t) ((t % dv[d].h) << 8 | dl));
        }
        if (!ok || st_ah)
            fail("%s%s drive %02X sector %u count %d: AH=%02X", x ? "EDD " : "CHS ", wr ? "write" : "read", dl, lba, n, st_ah);
        else if (!wr)
            verify(d, lba, n, b, x ? "EDD read" : "CHS read");
        if (b[n * 512] != 0x5c)
            fail("wrote past the buffer");
        if (rnd(12) == 0) {
            if (x ? !edd(0x44, dl, lba, (uint16_t) n, 0, 0) : 0)
                fail("AH=44h drive %02X sector %u: AH=%02X", dl, lba, st_ah);
        }
    }
}

static void
readback(void)
{
    long k = 0;
    for (int i = 0; i < 65536 && errors < 10; i++)
        for (node_t *n = shadow.h[i]; n; n = n->next) {
            int d = (int) (n->key >> 32);
            if (++k % 5)
                continue;
            if (dv[d].edd) {
                if (!edd(0x42, (uint8_t) (first + d), (uint32_t) n->key, 1, 0, 0x2000))
                    fail("read back: AH=%02X", st_ah);
                else
                    verify(d, (uint32_t) n->key, 1, buf, "read back");
            }
        }
}

/* Requests the BIOS must refuse, or must answer in a fixed way. */
static void
odd_cases(void)
{
    uint8_t dl = (uint8_t) first;

    if (!ndv || !dv[0].edd)
        return;
    pc.s[C186_ES] = 0x2000;
    if (int13(0x0201, 0, 0x0000, dl) || st_ah != 1)
        fail("sector 0: AH=%02X", st_ah);
    if (int13(0x0200, 0, 0x0001, dl) || st_ah != 1)
        fail("count 0: AH=%02X", st_ah);
    if (!(link_at[0] && dv[0].total == 0x0fffffff) && (edd(0x42, dl, dv[0].total - 1, 2, 0, 0x2000) || st_ah != 4))
        fail("read past the end: AH=%02X", st_ah);
    if (!(link_at[0] && dv[0].total == 0x0fffffff) && (edd(0x43, dl, dv[0].total, 1, 0, 0x2000) || st_ah != 4))
        fail("write past the end: AH=%02X", st_ah);
    if (!edd(0x42, dl, dv[0].total - 1, 1, 0, 0x2000))
        fail("read after an error: AH=%02X", st_ah);
    int13(0x4142, 0, 0, dl);
    if (st_ah != 1)
        fail("AH=41h without 55AAh");
    if (!int13(0x0000, 0, 0, dl) || st_ah)
        fail("reset: AH=%02X", st_ah);
    if (!edd(0x42, dl, 1000, 8, 0, 0x2000))
        fail("read after a reset: AH=%02X", st_ah);
    else
        verify(0, 1000, 8, buf, "after a reset");
    if (!int13(0x0d00, 0, 0, dl) || !int13(0x1000, 0, 0, dl) || !int13(0x0c01, 0, 1, dl) || !int13(0x1100, 0, 1, dl))
        fail("reset 0Dh, ready, seek or recalibrate: AH=%02X", st_ah);
    if (!int13(0x0401, 0, 1, dl) || int13(0x0501, 0, 1, dl) || int13(0x4500, 0, 0, dl))
        fail("verify, format or lock: AH=%02X", st_ah);
    int13(0x0800, 0, 0, (uint16_t) (first + ndv));
    if (!st_cf)
        fail("AH=08h for a drive that isn't there");
    ints13 = 0;
    int13(0x0201, 0, 1, 0); /* a floppy goes to INT 40h */
    if (ints13)
        fail("floppy went to the wrong place");
}

/* -W: what was written to the drives, and whether it is a copy of drive 0 */
static void
written(void)
{
    for (int d = 0; d < 4; d++) {
        long     n = 0, copy = 0;
        uint32_t lo = ~0u, hi = 0;
        for (int i = 0; i < 65536; i++)
            for (node_t *p = disk.h[i]; p; p = p->next)
                if ((int) (p->key >> 32) == d) {
                    uint32_t v[2], a = (uint32_t) p->key;
                    memcpy(v, p->data, 8);
                    n++, copy += v[0] == a && v[1] == 0xd0000000;
                    lo = a < lo ? a : lo, hi = a > hi ? a : hi;
                }
        if (n)
            printf("physical drive %d: %ld sectors written, %u to %u, %ld are copies of drive 0\n", d, n, lo, hi, copy);
    }
}

static uint8_t *
load(const char *fn, size_t n)
{
    uint8_t *b = malloc(n);
    FILE    *f = fopen(fn, "rb");
    if (!f || fread(b, 1, n, f) != n) {
        printf("can't read %s\n", fn);
        exit(2);
    }
    fclose(f);
    return b;
}

static void
card_ready(void)
{
    acard_run(card, ACARD_HZ);
    for (int i = 0; i < 400 && acard_inb(card, 8) & 0x80; i++)
        acard_run(card, ACARD_HZ / 20);
    /* the A0h answer in 1F6h tells which ROM address the card has */
    static const uint8_t  t[7]   = { 0x55, 0xaa, 0x5a, 0xa5, 0, 0xa0, 0xa0 };
    static const uint16_t rom[8] = { 0xdc00, 0xdc00, 0xdc00, 0xd800, 0xd400, 0xd000, 0xcc00, 0xc800 };
    for (int i = 0; i < 7; i++)
        acard_outb(card, i + 1, t[i]);
    acard_run(card, ACARD_HZ / 1000);
    for (int i = 0; i < 4000 && acard_inb(card, 8) & 0x80; i++)
        acard_run(card, ACARD_HZ / 1000);
    seg = rom[acard_inb(card, 6) & 7];
    if (loglev)
        printf("A0h: status %02X, %02X %02X %02X %02X %02X %02X, ROM at %04X\n", acard_inb(card, 8), acard_inb(card, 1), acard_inb(card, 2), acard_inb(card, 3), acard_inb(card, 4), acard_inb(card, 5), acard_inb(card, 6), seg);
    acard_inb(card, 7);
}

int
main(int argc, char **argv)
{
    acard_cfg_t cfg;
    uint32_t    mb[4] = { 400, 0, 0, 0 };
    const char *fn = NULL, *old = NULL, *fwfn = NULL, *oldfw = NULL;
    int         ops = 150, hds = 2, dump = 0, mode = 0, bits = 0, relink = 0, noedd = 0;

    memset(&cfg, 0, sizeof(cfg));
    cfg.pages[0] = 0x1000;
    setvbuf(stdout, NULL, _IONBF, 0);
    seg = 0xc800;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (a[0] != '-') {
            fn = a;
            continue;
        }
        if (a[1] == 'v') { screen = 1; continue; }
        if (a[1] == 'S') { steps = 1; continue; } /* show the screen before each key */
        if (a[1] == 'W') { atexit(written); continue; }
        if (a[1] == 'd') { dump = 1; continue; }
        if (a[1] == '1') { relink = 1; continue; } /* the second drive of a cable linked to the first one */
        if (a[1] == 'Z') { zero_stack = 1; continue; }
        if (a[1] == 'k') { late_keys = 1; continue; } /* the keys are for the second boot */
        if (a[1] == 'N') { noedd = 1; continue; }  /* expect no extensions */
        if (a[1] == 'K' && i + 1 < argc) { /* keys for the setup utility, in hex; F2 first */
            char *q = argv[++i];
            while (*q && nkeys < 64) {
                wkey[nkeys] = *q == '+';
                q += *q == '+';
                keys[nkeys++] = (uint16_t) strtoul(q, &q, 16);
                if (*q)
                    q++;
            }
            continue;
        }
        if (++i >= argc)
            return 2;
        switch (a[1]) {
            case 's': sscanf(argv[i], "%u,%u,%u,%u", &mb[0], &mb[1], &mb[2], &mb[3]); break;
            case 'f': fwfn = argv[i]; break;   /* the card's firmware */
            case 'F': oldfw = argv[i]; break;  /* the firmware at the first boot */
            case 'o': old = argv[i]; break;    /* the BIOS at the first boot */
            case 'T': trace_cmd = (int) strtoul(argv[i], 0, 16); break;
            case 't': trace_n = atoi(argv[i]); break;
            case 'B': bp_ip[nbp++ & 7] = (uint16_t) strtoul(argv[i], 0, 16); break;
            case 'n': ops = atoi(argv[i]); break;
            case 'x': rng = (uint32_t) strtoul(argv[i], 0, 0) * 2654435761u + 1; break;
            case 'h': hds = atoi(argv[i]); break;  /* drives in the PC's CMOS */
            case 'l': loglev = atoi(argv[i]); break;
            case 'c': sscanf(argv[i], "%u,%u", &link_at[0], &link_at[1]); break; /* sectors of the first of two linked drives, C and D */
            case 'm': mode = atoi(argv[i]) + 1; break; /* INT 13h: 0 main board, 1 ROM, 2 RAM */
            case 'b': bits = (int) strtoul(argv[i], 0, 16); break; /* option bits: 1 cache off, 2 write through, 4/8 hot fix, 10/20 remap */
            case 'p': sscanf(argv[i], "%x,%x", &cfg.pages[0], &cfg.pages[1]); break;
        }
    }
    if (!fn || !fwfn)
        return 2;
    (void) want;
    uint8_t *img = load(fn, 0x4000), *first_img = old ? load(old, 0x4000) : img;
    uint8_t *fw = load(fwfn, 0x8000);
    cfg.rom = oldfw ? load(oldfw, 0x8000) : fw;
    for (int d = 0; d < 4; d++) {
        uint32_t n = mb[d] >= 131072 ? 0x0fffffff : mb[d] * 2048, c = n / 1008;
        cfg.drive[d].sectors = n;
        cfg.drive[d].cyls    = (uint16_t) (c > 16383 ? 16383 : c);
        cfg.drive[d].heads = 16, cfg.drive[d].spt = 63;
        snprintf(cfg.drive[d].model, 41, "ATPC DRIVE %d", d);
        snprintf(cfg.drive[d].serial, 21, "%08d", d);
        snprintf(cfg.drive[d].fw, 9, "1.0");
    }
    memset(cfg.eeprom, 0xff, sizeof(cfg.eeprom));
    nkeys0 = late_keys ? 0 : nkeys;
    int nk = nkeys;
    cfg.read = cb_read, cfg.write = cb_write, cfg.host_irq = cb_irq, cfg.log = cb_log, cfg.log_level = loglev;
    card = acard_new(&cfg);
    for (int boot = 0; boot < 3; boot++) {
        card_ready();
        if (!late_keys && keypos && keypos == nkeys)
            nkeys = 0; /* typed once */
        pc_power(1, hds);
        npost_keys = boot != 0; /* only the first time */
        if (late_keys)
            nkeys = boot == 1 ? nk : 0;
        if (!post(boot || !old ? img : first_img)) {
            show();
            printf("Result: FAILED (POST did not finish)\n");
            return 1;
        }
        printf("boot %d: %.0f ms, memory %u KB, INT 13h %04X:%04X, %u disks, EEPROM writes %u\n", boot, (double) pc_ps / 1e9, m_rw(NULL, 0x413), m_rw(NULL, 0x4e),
               m_rw(NULL, 0x4c), mem[0x475], card->ee_writes);
        if (dump)
            for (int i = 0; i < 2; i++) {
                printf("   ee %02X:", i * 16);
                for (int j = 0; j < 8; j++)
                    printf(" %04X", card->ee[i * 8 + j]);
                printf("\n");
            }
        drives(0);
        if (!boot) { /* change the setup, swap the ROMs */
            uint8_t *e = (uint8_t *) card->ee, s = 0;
            if (mode)
                e[8] = (uint8_t) ((e[8] & 0x3f) | (mode - 1) << 6);
            e[0x1c] = (uint8_t) (e[0x1c] | bits);
            if (relink)
                e[0x1d] &= 0xf0;
            for (int i = 0; i < 31; i++)
                s = (uint8_t) (s + e[i]);
            e[31] = (uint8_t) -s;
            memcpy(card->rom, fw, 0x8000);
            acard_reset(card);
            if (bits & 0x0c && !late_keys) { /* the setup's "initialize the hot fix area" */
                card_ready();
                pc_power(1, hds);
                npost_keys = 0; /* start-up says that the area isn't initialized, and waits */
                if (!post(img))
                    fail("start-up without a hot fix list");
                if (!npost_keys)
                    fail("no warning about the hot fix area");
                card_ready(); /* unlocks */
                for (int d = 0; d < 2; d++)
                    if (bits & 4 << d && setup_cmd(0xb1, (uint8_t) d) && setup_cmd(0xb1, (uint8_t) (2 + d)))
                        fail("hot fix list of drive %d", d);
                acard_run(card, ACARD_HZ);
                acard_reset(card);
            }
            continue;
        }
        if (!ndv)
            fail("no drives");
        for (int d = 0; d < ndv; d++)
            if (dv[d].edd == noedd)
                fail("drive %02X: extensions", 0x80 + d);
        if (ndv && boot == 1) {
            io_test(ops);
            odd_cases();
            io_test(ops / 4);
        } else
            readback();
        acard_run(card, ACARD_HZ * 10); /* ten seconds: the write-back empties the cache */
        acard_reset(card);
    }
    printf("card interrupts taken by the PC: %d, card violations %u\nResult: %s (%d errors)\n", irq_hits, card->violations, errors ? "FAILED" : "passed", errors);
    return errors != 0;
}
