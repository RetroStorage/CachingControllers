/*
 * attest: tests the firmware of the ATronics VL-CACHE against the emulated card.
 * It plays the PC: sets the card up as its BIOS does, then writes and reads at
 * random places and compares, on the PC side and on the disks.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "acard.h"

#define CLK_US (ACARD_HZ / 1000000)
/* ---- Sparse sector store ------------------------------------------------ */

typedef struct node {
    struct node *next;
    uint64_t     key;
    uint8_t      data[512];
} node_t;

typedef struct {
    node_t *h[65536];
    long    n;
} store_t;

static store_t disk;   /* what the card wrote to the drives */
static store_t shadow; /* what the PC wrote: the truth */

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
    s->n++;
    return *p;
}

/* A sector nobody wrote holds its own drive and address, over and over. */
static void
st_read(store_t *s, int drive, uint32_t lba, uint8_t *buf)
{
    node_t *n = st_find(s, ((uint64_t) drive << 32) | lba, 0);

    if (n)
        memcpy(buf, n->data, 512);
    else
        for (int i = 0; i < 512; i += 8) {
            uint32_t v[2] = { lba, 0xd0000000u | (uint32_t) (drive << 16) | (uint32_t) i };
            memcpy(buf + i, v, 8);
        }
}

static void
st_write(store_t *s, int drive, uint32_t lba, const uint8_t *buf)
{
    memcpy(st_find(s, ((uint64_t) drive << 32) | lba, 1)->data, buf, 512);
}

/* ---- The card's callbacks ----------------------------------------------- */

static acard_t *card;
static int      irq_level, irq_count, loglev, verbose, trace_lev = 2, gap_us = 300, fast_pc;
static double   trace_ms = -1;
static uint8_t  ee[32]; /* the settings */

/* Bad sectors: one in every bad_mod, on one drive (or on all: -1). They can't be read; with -w not written either. */
static uint32_t bad_mod;
static int      bad_drive = -1, bad_wr, reset_1in;
static long     n_part, n_full, n_resets;

static int
is_bad(int drive, uint32_t lba)
{
    return bad_mod && (bad_drive < 0 || drive == bad_drive) && lba % bad_mod == bad_mod / 2;
}

static int
cb_read(void *ctx, int drive, uint32_t lba, uint8_t *buf)
{
    (void) ctx;
    if (is_bad(drive, lba))
        return 1;
    st_read(&disk, drive, lba, buf);
    return 0;
}

static int
cb_write(void *ctx, int drive, uint32_t lba, const uint8_t *buf)
{
    (void) ctx;
    if (bad_wr && is_bad(drive, lba))
        return 1;
    st_write(&disk, drive, lba, buf);
    return 0;
}

static void
cb_irq(void *ctx, int level)
{
    (void) ctx;
    if (level && !irq_level)
        irq_count++;
    irq_level = level;
}

static void
cb_log(void *ctx, int level, const char *line)
{
    (void) ctx;
    if (level <= loglev)
        printf("[%9.3f ms] %s\n", card ? (double) card->now / (ACARD_HZ / 1000) : 0.0, line);
}

/* ---- PC side ------------------------------------------------------------ */

static int      errors, got_n; /* sectors the PC got from the last read */
static uint8_t  last_status, last_error;
static uint32_t geo_h[2], geo_s[2], geo_c[2], geo_n[2];

static void
result(void)
{
    if (card && card->violations) {
        printf("  FAIL: %u forbidden uses of the chip\n", card->violations);
        errors++;
    }
    printf("Result: %s (%d errors)\n", errors ? "FAILED" : "passed", errors);
    exit(errors != 0);
}

static void
fail(const char *fmt, ...)
{
    char    line[512];
    va_list ap;

    va_start(ap, fmt);
    vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    errors++;
    if (errors <= 20 || verbose)
        printf("  FAIL: %s\n", line);
    if (card && card->cpu.stop)
        result();
}

static void
hang(const char *what)
{
    char d[400];

    acard_describe(card, d, sizeof(d));
    fail("timeout: %s\n        %s", what, d);
    result();
}

static void
run_us(uint32_t us)
{
    if (trace_ms >= 0 && (double) card->now >= trace_ms * (ACARD_HZ / 1000))
        card->cfg.log_level = loglev = trace_lev;
    acard_run(card, us * CLK_US);
}

static int
wait_status(uint8_t mask, uint8_t val, uint32_t ms)
{
    for (uint32_t i = 0; i < ms * 100; i++) {
        if ((acard_inb(card, 8) & mask) == val)
            return 1;
        run_us(10);
    }
    return 0;
}

static int
wait_irq(uint32_t ms)
{
    for (uint32_t i = 0; i < ms * 100; i++) {
        if (irq_level)
            return 1;
        run_us(10);
    }
    return 0;
}

static void
task(uint8_t feat, uint8_t cnt, uint8_t sec, uint8_t cl, uint8_t ch, uint8_t dh, uint8_t cmd)
{
    if (!wait_status(0x80, 0, 30000))
        hang("BUSY before a command");
    if (!fast_pc)
        run_us(gap_us); /* BIOS and DOS between two commands */
    acard_outb(card, 8, 8);
    acard_outb(card, 1, feat);
    acard_outb(card, 2, cnt);
    acard_outb(card, 3, sec);
    acard_outb(card, 4, cl);
    acard_outb(card, 5, ch);
    acard_outb(card, 6, dh);
    acard_outb(card, 7, cmd);
    run_us(2);
}

/* wide: 32 bits at a time, 8 MB/s; else 16 bits and 4 MB/s */
static void
get_sector(uint8_t *buf, int wide)
{
    for (int i = 0; i < 512; i += wide ? 4 : 2) {
        uint32_t v = wide ? acard_ind(card) : acard_inw(card);
        memcpy(buf + i, &v, wide ? 4 : 2);
        if (!fast_pc && !(i & (wide ? 63 : 31)))
            run_us(8);
    }
    run_us(fast_pc ? 2 : 50);
}

static void
put_sector(const uint8_t *buf, int wide)
{
    for (int i = 0; i < 512; i += wide ? 4 : 2) {
        uint32_t v = 0;
        memcpy(&v, buf + i, wide ? 4 : 2);
        if (wide)
            acard_outd(card, v);
        else
            acard_outw(card, (uint16_t) v);
        if (!fast_pc && !(i & (wide ? 63 : 31)))
            run_us(8);
    }
    run_us(fast_pc ? 2 : 50);
}

static int
end_status(const char *what)
{
    last_status = acard_inb(card, 7);
    last_error  = acard_inb(card, 1);
    if (last_status & 1) {
        if (verbose)
            printf("    %s: status %02X error %02X\n", what, last_status, last_error);
        return 0;
    }
    return 1;
}

/* The PC resets the card, as a driver does after a time-out. */
static void
pc_reset(void)
{
    acard_outb(card, 8, 0x0c);
    run_us(10);
    acard_outb(card, 8, 0x08);
    run_us(2000);
    if (!wait_status(0x80, 0, 31000))
        hang("BUSY after a reset by the PC");
    acard_inb(card, 7);
    irq_level = 0;
}

static int stop_at = -1; /* the PC stops taking sectors after this many */

/* The registers after a command: the last sector, or the one that failed. */
static uint32_t
reg_lba(int drive, int use_lba)
{
    uint32_t s = acard_inb(card, 3), c = acard_inb(card, 4) | (uint32_t) acard_inb(card, 5) << 8, h = acard_inb(card, 6) & 15;

    if (use_lba)
        return s | c << 8 | h << 24;
    return (c * geo_h[drive] + h) * geo_s[drive] + s - 1;
}

/* READ and WRITE SECTORS (20h/30h) or the card's 32-bit ones (B2h/B3h). Returns 1 if the card reported success. */
static int
rw(int drive, uint32_t lba, int count, uint8_t *buf, int write, int use_lba, int wide)
{
    uint8_t  s, l, h, dh;
    uint32_t r;

    if (use_lba) {
        s  = (uint8_t) lba;
        l  = (uint8_t) (lba >> 8);
        h  = (uint8_t) (lba >> 16);
        dh = (uint8_t) (0xe0 | (drive << 4) | (lba >> 24));
    } else {
        uint32_t t = lba / geo_s[drive];
        s          = (uint8_t) (lba % geo_s[drive] + 1);
        dh         = (uint8_t) ((0xa0 + (drive << 4)) | (t % geo_h[drive]));
        t /= geo_h[drive];
        l = (uint8_t) t;
        h = (uint8_t) (t >> 8);
    }
    got_n = 0;
    task(0, (uint8_t) count, s, l, h, dh, wide ? (write ? 0xb3 : 0xb2) : write ? 0x30 : 0x20);
    for (int i = 0; i < count; i++) {
        if (!write && i == stop_at)
            return 1;
        if (write) {
            if (!wait_status(0x88, 0x08, 5000)) {
                if (!(acard_inb(card, 8) & 0x81))
                    fail("write: no DRQ, status %02X", acard_inb(card, 8));
                else if (acard_inb(card, 8) & 1)
                    return end_status("write");
                hang("DRQ for a write");
            }
            put_sector(buf + i * 512, wide);
        }
        if (!wait_irq(60000))
            hang(write ? "interrupt after a written sector" : "interrupt for a read sector");
        if (!end_status(write ? "write" : "read"))
            return 0;
        if (!write) {
            if (!(last_status & 8)) {
                fail("read: interrupt without DRQ, status %02X", last_status);
                return 0;
            }
            get_sector(buf + i * 512, wide);
            got_n++;
        }
    }
    if (!wait_status(0x80, 0, 5000))
        hang("BUSY at the end of a command");
    r = reg_lba(drive, use_lba);
    if (r != lba + (uint32_t) count - 1)
        fail("registers after %s drive %d sector %u count %d: sector %u", write ? "write" : "read", drive, lba, count, r);
    return 1;
}

static int
no_data(uint8_t f, uint8_t cnt, uint8_t sec, uint8_t cl, uint8_t ch, uint8_t dh, uint8_t cmd)
{
    task(f, cnt, sec, cl, ch, dh, cmd);
    if (!wait_irq(120000))
        hang("interrupt for a command without data");
    return end_status("command");
}

static void
unlock(void)
{
    if (!no_data(0x55, 0xaa, 0x5a, 0xa5, 0, 0xa0, 0xa0))
        fail("A0h (unlock) failed");
}

static void
lock(void)
{
    if (!no_data(0xaa, 0x55, 0xa5, 0x5a, 0, 0xa0, 0xa1))
        fail("A1h (lock) failed");
}

static void
flush(void)
{
    unlock();
    if (!no_data(0, 0, 0, 0, 0, 0xa0, 0xa3))
        fail("flush reported an error");
    lock();
}

/* ---- Tests -------------------------------------------------------------- */

static uint32_t rng = 1;

static uint32_t
rnd(uint32_t n)
{
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return n ? rng % n : 0;
}

static uint32_t phys_n[4]; /* sectors of the drives as the card uses them */
static int      ld_first[2], ld_next[2], hotfix, raw_b1;

/* The physical place of a PC drive's sector. */
static int
place(int ld, uint32_t *lba)
{
    int d = ld_first[ld];

    if (ld_next[ld] >= 0 && *lba >= phys_n[d]) {
        *lba -= phys_n[d];
        return ld_next[ld];
    }
    return d;
}

static void
check(int drive, uint32_t lba, int count, const uint8_t *buf, const char *how)
{
    for (int i = 0; i < count; i++) {
        uint8_t want[512];

        st_read(&shadow, drive, lba + (uint32_t) i, want);
        if (memcmp(want, buf + i * 512, 512)) {
            uint32_t got[2], exp[2];

            memcpy(got, buf + i * 512, 8);
            memcpy(exp, want, 8);
            fail("%s drive %d sector %u (%u of %d): got %08X %08X, wanted %08X %08X", how, drive, lba + (uint32_t) i, i + 1, count,
                 got[0], got[1], exp[0], exp[1]);
            return;
        }
    }
}

/* The last cylinders of a drive with hot fix hold its list and spares. */
static int
in_hotfix(int d, uint32_t lba)
{
    return hotfix && lba + 2016 >= phys_n[d];
}

/* After a flush, the disks must hold what the PC wrote, and nothing else. shadow is by physical drive. */
static void
check_disk(void)
{
    long bad = 0, stray = 0;

    for (int i = 0; i < 65536; i++)
        for (node_t *n = shadow.h[i]; n; n = n->next) {
            uint8_t d[512];
            if (bad_wr && is_bad((int) (n->key >> 32), (uint32_t) n->key))
                continue; /* it's in a spare; the read test sees that */
            st_read(&disk, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++bad <= 5)
                fail("on disk: drive %d sector %u isn't what was written", (int) (n->key >> 32), (uint32_t) n->key);
        }
    for (int i = 0; i < 65536; i++)
        for (node_t *n = disk.h[i]; n; n = n->next) {
            uint8_t d[512];

            if (st_find(&shadow, n->key, 0) || in_hotfix((int) (n->key >> 32), (uint32_t) n->key))
                continue;
            st_read(&shadow, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++stray <= 5)
                fail("on disk: drive %d sector %u was written, but the PC never wrote there", (int) (n->key >> 32), (uint32_t) n->key);
        }
    if (bad > 5 || stray > 5)
        printf("        ... %ld wrong and %ld stray sectors in all\n", bad, stray);
}

static uint32_t only = UINT32_MAX;

static int
regions(int ld, uint32_t *r)
{
    static const uint32_t at[] = { 0,          0x7ff00,    0xff00,     0xfff00,    0xffff00,  16383u * 16 * 63 - 256,
                                   0x1ffff00,  0x3ffff00,  0x7ffff00,  0xfffff00 };
    int                   n    = 0;

    for (unsigned i = 0; i < sizeof(at) / sizeof(at[0]); i++)
        if (at[i] + 4096 < geo_n[ld])
            r[n++] = at[i];
    if (ld_next[ld] >= 0)
        r[n++] = phys_n[ld_first[ld]] - 150; /* across the link */
    r[n++] = geo_n[ld] - 4096;
    return n;
}

static int ident_1in, extra_1in, new_fw;

/* A setup command that sends one sector, 32 bits at a time. */
static int
one_sector(uint8_t f, uint8_t dh, uint8_t cmd, uint8_t *buf, int wide)
{
    task(f, 0, 0, 0, 0, dh, cmd);
    if (!wait_status(0x80, 0, 30000))
        hang("end of BUSY in a service command");
    if (!end_status("service command") || !(last_status & 8))
        return 0;
    get_sector(buf, wide);
    if (!wait_status(0x80, 0, 5000))
        hang("BUSY at the end of a service command");
    return 1;
}

static void
identify(int d, int show)
{
    uint8_t  b[512];
    uint16_t w[256];
    char     model[41];

    if (!one_sector(0, (uint8_t) (0xa0 | d << 4), 0xec, b, 0)) {
        fail("IDENTIFY drive %d: status %02X error %02X", d, last_status, last_error);
        return;
    }
    for (int i = 0; i < 256; i++)
        w[i] = (uint16_t) (b[i * 2] | (b[i * 2 + 1] << 8));
    for (int i = 0; i < 20; i++) {
        model[i * 2]     = (char) (w[27 + i] >> 8);
        model[i * 2 + 1] = (char) w[27 + i];
    }
    model[40] = 0;
    if (show)
        printf("IDENTIFY drive %d: %.24s CHS %u/%u/%u, w49 %04X, %u sectors\n", d, model, w[1], w[3], w[6], w[49], w[60] | ((uint32_t) w[61] << 16));
    if (memcmp(model, "ATTEST DRIVE", 12))
        fail("IDENTIFY drive %d: wrong data", d);
    if (new_fw && (w[1] != geo_c[d] || w[3] != geo_h[d] || w[6] != geo_s[d] || (w[60] | ((uint32_t) w[61] << 16)) != geo_n[d]))
        fail("IDENTIFY drive %d: %u/%u/%u %u, wanted %u/%u/%u %u", d, w[1], w[3], w[6], w[60] | ((uint32_t) w[61] << 16), geo_c[d], geo_h[d],
             geo_s[d], geo_n[d]);
}

/* The setup utility's commands, which must leave the cache alone. */
static void
extra_command(void)
{
    static uint8_t b[20 * 512], w[512];
    int            k = (int) rnd(4), d = (int) rnd(4);

    while (!phys_n[d])
        d = (d + 1) & 3;
    unlock();
    switch (k) {
        case 0: /* settings from the EEPROM */
            if (!one_sector(0, 0xa0, 0xa8, b, 1))
                fail("A8h");
            break;
        case 1: /* IDENTIFY of a drive */
            if (!one_sector((uint8_t) d, 0xa0, 0xaa, b, 1))
                fail("AAh");
            break;
        case 2: /* the drive's buffer: write it, read it back */
            for (int i = 0; i < 512; i++)
                w[i] = (uint8_t) rnd(256);
            task((uint8_t) d, 0, 0, 0, 0, 0xa0, 0xae);
            if (!wait_status(0x88, 0x08, 5000))
                hang("DRQ for AEh");
            put_sector(w, 1);
            if (!wait_status(0x80, 0, 20000))
                hang("end of BUSY in AEh");
            if (!one_sector((uint8_t) d, 0xa0, 0xad, b, 1) || memcmp(b, w, 512))
                fail("AEh and ADh: the drive's buffer has other data");
            break;
        default: /* the setup's texts */
            task(0, 0, 20, 0, 0, 0xa0, 0xb0);
            for (int i = 0; i < 20; i++) {
                if (!wait_status(0x88, 0x08, 20000))
                    hang("DRQ in B0h");
                get_sector(b + i * 512, 1);
            }
            if (memcmp(b, card->rom + 0x5800, sizeof(b)))
                fail("B0h: wrong data");
    }
    acard_inb(card, 7);
    lock();
}

static void
stamp(uint8_t *buf, int drive, uint32_t lba, int n, uint32_t i)
{
    for (int s = 0; s < n; s++) {
        uint32_t v[2] = { lba + (uint32_t) s, 0xa5000000u | (uint32_t) (drive << 20) | i };
        uint32_t a    = lba + (uint32_t) s;
        int      p    = place(drive, &a);

        for (int k = 0; k < 512; k += 8)
            memcpy(buf + s * 512 + k, v, 8);
        st_write(&shadow, p, a, buf + s * 512);
    }
}

/* -Z: many big reads in a row from sector 0. */
static void
big_reads(int use_lba, int wide)
{
    static uint8_t   buf[256 * 512];
    static const int cnt[] = { 32, 64, 128, 255, 256 };

    for (int k = 0; k < 5; k++)
        for (int i = 0, before = errors; i < 12 && errors == before; i++) {
            uint32_t a = 0;
            memset(buf, 0xee, sizeof(buf));
            if (!rw(0, 0, cnt[k], buf, 0, use_lba, wide))
                fail("big read %d of %d sectors", i + 1, cnt[k]);
            check(place(0, &a), a, cnt[k], buf, "big read");
        }
}

/* -Y: requests that go past the end must fail and must not touch the next drive. */
static void
past_end(int use_lba, int wide)
{
    static uint8_t buf[256 * 512];

    for (int d = 0; d < 2; d++) {
        uint32_t end = use_lba ? geo_n[d] : geo_c[d] * geo_h[d] * geo_s[d];
        if (!end || end < geo_n[d]) /* CHS on a big drive: behind its end the drive goes on */
            continue;
        memset(buf, 0x77, sizeof(buf));
        if (end < 0xffffff0) {
            if (rw(d, end - 3, 8, buf, 1, use_lba, wide))
                fail("a write over the end of drive %d worked", d);
            pc_reset();
        }
        if (rw(d, end - 3, 8, buf, 0, use_lba, wide))
            fail("a read over the end of drive %d worked", d);
        pc_reset();
        if (!rw(d, end - 3, 3, buf, 0, use_lba, wide))
            fail("the last sectors of drive %d can't be read", d);
        uint32_t a = end - 3;
        int      p = place(d, &a);
        check(p, a, 3, buf, "end");
    }
}

static void
random_io(int use_lba, int wide, int ops)
{
    static uint8_t buf[256 * 512];
    int            before = errors;
    uint32_t       rd = 0, wr = 0, d0 = card->n_rd, w0 = card->n_wr, e0 = card->n_err;
    uint64_t       t0 = card->now;
    char           name[40];

    snprintf(name, sizeof(name), "%s %s", use_lba ? "LBA" : "CHS", wide ? "B2h/B3h" : "20h/30h");
    for (int i = 0; i < ops; i++) {
        uint32_t r[20];
        int      drive = geo_n[1] && geo_n[0] ? (int) rnd(2) : geo_n[1] ? 1 : 0;
        int      nr    = regions(drive, r);
        uint32_t base  = (only != UINT32_MAX) ? only : r[rnd((uint32_t) nr)];
        uint32_t span  = rnd(4) ? 300 : 3800;
        uint32_t lba   = base + rnd(span);
        int      n     = rnd(3) ? (int) rnd(16) + 1 : rnd(20) ? (int) rnd(64) + 1 : (int) rnd(256) + 1;
        int      write = rnd(5) < 2;
        int      ok, brk = 0;

        if (!use_lba && lba + (uint32_t) n > (uint64_t) geo_c[drive] * geo_h[drive] * geo_s[drive])
            continue;
        if (lba + (uint32_t) n > geo_n[drive])
            continue;
        if (write && bad_wr && (ee[0x1c] & 1)) { /* past the cache the PC gets the error: nothing to test */
            int skip = 0;
            for (int s = 0; s < n; s++) {
                uint32_t a = lba + (uint32_t) s;
                int      p = place(drive, &a);
                skip |= is_bad(p, a);
            }
            if (skip)
                continue;
        }
        if (write) {
            stamp(buf, drive, lba, n, (uint32_t) i);
            ok = rw(drive, lba, n, buf, 1, use_lba, wide);
            wr += (uint32_t) n;
        } else {
            if (n > 1 && reset_1in && !rnd((uint32_t) reset_1in)) {
                brk     = 1;
                stop_at = (int) rnd((uint32_t) n);
            }
            memset(buf, 0xee, (size_t) n * 512);
            ok      = rw(drive, lba, n, buf, 0, use_lba, wide);
            stop_at = -1;
            for (int s = 0; s < got_n; s++) {
                uint32_t a = lba + (uint32_t) s;
                int      p = place(drive, &a), e = errors;

                check(p, a, 1, buf + s * 512, name);
                if (errors != e)
                    break;
            }
            rd += (uint32_t) got_n;
            if (!ok && bad_mod) { /* only right when a bad sector was asked for */
                uint32_t a = lba + (uint32_t) got_n;
                int      p = place(drive, &a);

                if (is_bad(p, a) && !(last_error & 0x04)) {
                    uint32_t at = reg_lba(drive, use_lba);
                    if (at != lba + (uint32_t) got_n)
                        fail("read %u count %d failed at %u, but the registers say %u", lba, n, lba + (uint32_t) got_n, at);
                    ok = 1;
                    if (got_n)
                        n_part++;
                    else
                        n_full++;
                }
            }
            if (brk && ok) {
                run_us(rnd(3) ? rnd(1200) : rnd(30));
                pc_reset();
                n_resets++;
            }
        }
        if (!ok)
            fail("%s %s drive %d sector %u count %d: status %02X error %02X", name, write ? "write" : "read", drive, lba, n, last_status,
                 last_error);
        if (errors - before > 200) {
            printf("  too many errors, stopping this test\n");
            break;
        }
        if (ident_1in && !rnd((uint32_t) ident_1in))
            identify(drive, 0);
        if (extra_1in && !rnd((uint32_t) extra_1in))
            extra_command();
        if (!rnd(20))
            run_us(rnd(1500000)); /* idle, so write-back gets going */
    }
    flush();
    check_disk();
    if (bad_mod)
        printf("  bad sectors: %ld reads ended in an error, %ld of them after some good sectors\n", n_part + n_full, n_part);
    if (n_resets)
        printf("  reads broken off: %ld by a reset\n", n_resets);
    printf("  %-12s %s: PC read %u / wrote %u sectors in %.1f s; drives read %u / wrote %u, %u drive errors\n", name,
           errors == before ? "pass" : "FAIL", rd, wr, (double) (card->now - t0) / ACARD_HZ, card->n_rd - d0, card->n_wr - w0,
           card->n_err - e0);
}

static void
wipe(void)
{
    store_t *s[2] = { &disk, &shadow };

    for (int k = 0; k < 2; k++) {
        for (int i = 0; i < 65536; i++)
            for (node_t *n = s[k]->h[i], *x; n; n = x) {
                x = n->next;
                free(n);
            }
        memset(s[k], 0, sizeof(store_t));
    }
}

/* ---- Set-up -------------------------------------------------------------- */



static void
rec(int off, uint32_t c, uint32_t h, uint32_t s)
{
    ee[off]     = (uint8_t) c;
    ee[off + 1] = (uint8_t) (c >> 8);
    ee[off + 2] = (uint8_t) h;
    ee[off + 3] = (uint8_t) s;
}

static void
start(void)
{
    uint64_t t0 = card->now;
    uint8_t  b[512] = { 0 };
    uint8_t  v[7];

    if (!wait_status(0x80, 0, 120000))
        hang("power-on: the card never got ready");
    run_us(200000);
    acard_inb(card, 7);
    unlock();
    for (int i = 1; i < 7; i++)
        v[i] = acard_inb(card, i);
    if (!no_data(0, 0, 0, 0, 0, 0xa0, 0xa2))
        fail("A2h failed");
    printf("ready after %.0f ms; A0h: %02X %02X %02X %02X %02X %02X; banks %u + %u * 256 KB, flags %02X mode %02X; ",
           (double) (card->now - t0) / (ACARD_HZ / 1000) - 200, v[1], v[2], v[3], v[4], v[5], v[6], acard_inb(card, 1), acard_inb(card, 2),
           acard_inb(card, 5), acard_inb(card, 6));
    memcpy(b, ee, 32);
    task(0, 1, 0, 0, 0, 0xa0, 0xa9);
    if (!wait_status(0x88, 0x08, 5000))
        hang("DRQ for A9h");
    put_sector(b, 1);
    if (!wait_irq(60000))
        hang("A9h");
    if (!end_status("A9h"))
        fail("A9h (settings) failed");
    for (int d = 0; hotfix && d < 2; d++) {
        if (!(hotfix & 4 << d))
            continue;
        if (!raw_b1)
            no_data((uint8_t) d, 0, 0, 0, 0, 0xa0, 0xb1); /* the BIOS asks first; the original firmware needs that */
        if (!no_data((uint8_t) (2 + d), 0, 0, 0, 0, 0xa0, 0xb1) || !no_data((uint8_t) d, 0, 0, 0, 0, 0xa0, 0xb1))
            fail("B1h (hot fix) drive %d", d);
    }
    if (!no_data(0, 0, 0, 0, 0, 0xa0, 0xaf) || acard_inb(card, 2))
        fail("AFh: drives missing: %02X", acard_inb(card, 2));
    if (!no_data(1, 0, 0, 0, 0, 0xa0, 0xa5))
        fail("A5h failed");
    lock();
    printf("line %u sectors, %u sets of %u\n", card->ram[0x91], card->ram[0x1ca], card->ram[0x1cc]);
}

static void
usage(void)
{
    puts("attest [options] FIRMWARE.BIN   32 KB image of the VL-CACHE\n"
         "  -s MB,..   disk sizes in MB of 2^20 bytes: bus 1 master, slave, bus 2 master, slave (default 400)\n"
         "  -N         new firmware: LBA, so the test expects its IDENTIFY and full sizes\n"
         "  -g N       cache line in the settings: 0 = 2K .. 3 = 16K (default 1)\n"
         "  -r A,B     sectors in the two memory banks: 1024, 4096 or 16384 (default 4096,0)\n"
         "  -l         second drives are linked (default: off)\n"
         "  -o N       options byte: 1 cache off, 2 write through, 4/8 hot fix on C/D (default 0)\n"
         "  -m N       options3 byte: 10h = 33 MHz\n"
         "  -p LIST    b B2h/B3h, s 20h/30h by CHS; B, S the same by LBA (default bs)\n"
         "  -n N       commands per test (default 400)\n"
         "  -a SECTOR  keep all random addresses near this sector\n"
         "  -b N       one sector in N can't be read (-w: nor written; -B D: only on drive D)\n"
         "  -R N       the PC resets the card in the middle of one read in N\n"
         "  -I N       IDENTIFY after one command in N;  -E N  a setup command (A8h, AAh, ADh, AEh, B0h)\n"
         "  -Z         also big reads in a row from sector 0;  -Y  also requests past the end\n"
         "  -q         a bad sector comes with DRQ, as from some drives;  -i  INT 13h set to the card's own\n"
         "  -H         new hot fix lists without asking for the old ones first\n"
         "  -x SEED    -f fast PC   -v all failures   -L N log level   -t MS / -T MS trace from there");
    exit(2);
}

int
main(int argc, char **argv)
{
    static uint8_t rom[32768];
    acard_cfg_t    cfg = { 0 };
    const char    *fn = NULL, *protos = "bs";
    uint32_t       mb[4] = { 400, 0, 0, 0 }, pages[2] = { 4096, 0 }, seed = 1;
    int            ops = 400, line = 1, opt = 0, opt3 = 0, link = 0, big = 0, past = 0, sum = 0, trick = 0;

    setvbuf(stdout, NULL, _IONBF, 0);
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];

        if (a[0] != '-') {
            fn = a;
            continue;
        }
        switch (a[1]) {
            case 'v': verbose = 1; continue;
            case 'f': fast_pc = 1; continue;
            case 'l': link = 1; continue;
            case 'w': bad_wr = 1; continue;
            case 'Z': big = 1; continue;
            case 'Y': past = 1; continue;
            case 'N': new_fw = 1; continue;
            case 'q': cfg.err_drq = 1; continue;
            case 'i': trick = 1; continue;
            case 'H': raw_b1 = 1; continue;
            default: break;
        }
        if (++i >= argc)
            usage();
        switch (a[1]) {
            case 's': sscanf(argv[i], "%u,%u,%u,%u", &mb[0], &mb[1], &mb[2], &mb[3]); break;
            case 'g': line = atoi(argv[i]); break;
            case 'r': pages[1] = 0; sscanf(argv[i], "%u,%u", &pages[0], &pages[1]); break;
            case 'o': opt = (int) strtoul(argv[i], 0, 0); break;
            case 'm': opt3 = (int) strtoul(argv[i], 0, 0); break;
            case 'p': protos = argv[i]; break;
            case 'n': ops = atoi(argv[i]); break;
            case 'a': only = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'b': bad_mod = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'B': bad_drive = atoi(argv[i]); break;
            case 'R': reset_1in = atoi(argv[i]); break;
            case 'I': ident_1in = atoi(argv[i]); break;
            case 'E': extra_1in = atoi(argv[i]); break;
            case 'x': seed = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'L': loglev = atoi(argv[i]); break;
            case 't': trace_ms = strtod(argv[i], 0); break;
            case 'T': trace_lev = 3; trace_ms = strtod(argv[i], 0); break;
            default: usage();
        }
    }
    FILE *f = fn ? fopen(fn, "rb") : NULL;
    if (!f || fread(rom, 1, 32768, f) != 32768)
        usage();
    fclose(f);

    cfg.rom      = rom;
    cfg.pages[0] = pages[0];
    cfg.pages[1] = pages[1];
    hotfix       = opt & 0x0c;
    for (int d = 0; d < 4; d++) {
        uint32_t n = mb[d] >= 131072 ? 0x0fffffff : mb[d] * 2048, c = n / 1008;

        if (c > 16383)
            c = 16383;
        cfg.drive[d].sectors = n;
        cfg.drive[d].cyls    = (uint16_t) c;
        cfg.drive[d].heads   = 16;
        cfg.drive[d].spt     = 63;
        snprintf(cfg.drive[d].model, 41, "ATTEST DRIVE %d", d);
        snprintf(cfg.drive[d].serial, 21, "%08d", d);
        snprintf(cfg.drive[d].fw, 9, "1.0");
        if (!n)
            continue;
        phys_n[d] = new_fw && n > 16383 * 1008 ? n : c * 1008;
        rec(d * 5, c, 16, 63);
    }
    for (int k = 0; k < 2; k++) {
        int      a = k * 2, b = a + 1;
        uint32_t n = phys_n[a], c;

        ld_first[k] = a;
        ld_next[k]  = -1;
        if (!n)
            continue;
        if (link && phys_n[b]) {
            ld_next[k] = b;
            n += phys_n[b];
        }
        c = n / 1008 > 16383 && (new_fw || !ld_next[k]) ? 16383 : n / 1008;
        rec(0x14 + k * 4, c, 16, 63);
        geo_n[k] = new_fw && (phys_n[a] > 16383 * 1008 || (ld_next[k] >= 0 && phys_n[b] > 16383 * 1008)) ? n : c * 1008;
        geo_c[k] = c;
        geo_h[k] = 16;
        geo_s[k] = 63;
        if (hotfix & 4 << k) {
            if (geo_n[k] > c * 1008)
                geo_n[k] -= 257;
            else {
                geo_n[k] -= 1008;
                geo_c[k]--;
            }
        }
    }
    for (int k = 0; k < 2; k++)
        if (geo_n[k] > 0x0fffffff)
            geo_n[k] = 0x0fffffff; /* LBA28 */
    ee[0x1c] = (uint8_t) opt;
    ee[0x1d] = (uint8_t) (line << 4 | (link ? 0 : 0x0a));
    ee[0x1e] = (uint8_t) opt3;
    if (trick) /* INT 13h setting "the card's own" */
        ee[8] |= 0x40;
    for (int i = 0; i < 31; i++)
        sum += ee[i];
    ee[31] = (uint8_t) -sum;
    for (int i = 0; i < 64; i++)
        cfg.eeprom[i] = i < 16 ? (uint16_t) (ee[i * 2] | (ee[i * 2 + 1] << 8)) : 0xffff;

    cfg.read      = cb_read;
    cfg.write     = cb_write;
    cfg.host_irq  = cb_irq;
    cfg.log       = cb_log;
    cfg.log_level = loglev;
    card          = acard_new(&cfg);
    start();
    for (int d = 0; d < 2; d++)
        if (geo_n[d])
            identify(d, 1);
    for (const char *q = protos; *q; q++) {
        int use_lba = *q < 'a', wide = (*q | 32) == 'b';

        if (q != protos) { /* clean disks and a clean cache */
            wipe();
            acard_reset(card);
            irq_level = 0;
            start();
        }
        rng = seed * 2654435761u + 1;
        if (big)
            big_reads(use_lba, wide);
        if (past)
            past_end(use_lba, wide);
        random_io(use_lba, wide, ops);
    }
    result();
}
