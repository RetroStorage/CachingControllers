/*
 * tktest: run a Tekram Green Cache card's firmware from the command line and
 * play the PC's part. Every sector of the emulated disks has known contents,
 * so any read or write that goes to the wrong place is caught.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tcard.h"

#define CLK_US (TCARD_HZ / 1000000)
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

static tcard_t *card;
static int      irq_level, irq_count, loglev, verbose, trace_lev = 2, gap_us = 300, fast_pc;
static double   trace_ms = -1;
static int      strict_irq; /* -I: C1h must interrupt after every sector; the originals miss one */
static int      mirror; /* logical drive 0 is mirrored */
static int      fail_drive = -1; /* -F: this physical drive has gone bad */

/* Bad sectors: one in every bad_mod, on one drive (or on all: -1). They can be written, but not read. */
static uint32_t bad_mod;
static int      bad_drive = -1, reset_1in, abort_1in;
static long     n_part, n_full, n_resets, n_aborts;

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
    if (drive == fail_drive)
        return 1;
    st_read(&disk, drive, lba, buf);
    return 0;
}

static int
cb_write(void *ctx, int drive, uint32_t lba, const uint8_t *buf)
{
    (void) ctx;
    if (drive == fail_drive)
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
        printf("[%9.3f ms] %s\n", card ? (double) card->now / (TCARD_HZ / 1000) : 0.0, line);
}
/* ---- PC side ------------------------------------------------------------ */

static int      errors, got_n; /* sectors the PC got from the last read */
static uint8_t  last_status, last_error;
static uint32_t geo_h[4], geo_s[4], geo_c[4], geo_n[4];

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
    if (card && card->cpu.stop) {
        char d[400];
        tcard_describe(card, d, sizeof(d));
        printf("  card: %s\n", d);
        printf("Result: FAILED (card CPU stopped)\n");
        exit(1);
    }
}

static void
hang(const char *what)
{
    char d[400];

    tcard_describe(card, d, sizeof(d));
    fail("timeout: %s\n        %s", what, d);
    printf("Result: FAILED (card stopped answering)\n");
    exit(1);
}

static void
run_us(uint32_t us)
{
    if (trace_ms >= 0 && (double) card->now >= trace_ms * (TCARD_HZ / 1000))
        card->cfg.log_level = loglev = trace_lev;
    tcard_run(card, us * CLK_US);
}

static int
wait_status(uint8_t mask, uint8_t val, uint32_t ms)
{
    for (uint32_t i = 0; i < ms * 100; i++) {
        if ((tcard_inb(card, 8) & mask) == val)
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
    tcard_outb(card, 8, 8);
    tcard_outb(card, 1, feat);
    tcard_outb(card, 2, cnt);
    tcard_outb(card, 3, sec);
    tcard_outb(card, 4, cl);
    tcard_outb(card, 5, ch);
    tcard_outb(card, 6, dh);
    tcard_outb(card, 7, cmd);
    run_us(2);
}

static void
get_sector(uint8_t *buf)
{
    for (int i = 0; i < 512; i += 2) {
        uint16_t w = tcard_inw(card);
        buf[i]     = (uint8_t) w;
        buf[i + 1] = (uint8_t) (w >> 8);
        if (!fast_pc && !(i & 31))
            run_us(8); /* 4 MB/s */
    }
    run_us(100);
}

static void
put_sector(const uint8_t *buf)
{
    for (int i = 0; i < 512; i += 2) {
        tcard_outw(card, (uint16_t) (buf[i] | (buf[i + 1] << 8)));
        if (!fast_pc && !(i & 31))
            run_us(8);
    }
    run_us(100);
}

static int
end_status(const char *what)
{
    last_status = tcard_inb(card, 7);
    last_error  = tcard_inb(card, 1);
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
    tcard_outb(card, 8, 0x0c);
    run_us(10);
    tcard_outb(card, 8, 0x08);
    run_us(10);
    if (!wait_status(0x80, 0, 31000))
        hang("BUSY after a reset by the PC");
    tcard_inb(card, 7);
    irq_level = 0;
}

static int stop_at = -1; /* the PC stops taking sectors after this many */

/* Standard READ/WRITE SECTORS. Returns 1 if the card reported success. */
static int
std_rw(int drive, uint32_t lba, int count, uint8_t *buf, int write, int use_lba)
{
    uint8_t s, l, h, dh;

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
    task(0, (uint8_t) count, s, l, h, dh, write ? 0x30 : 0x20);
    for (int i = 0; i < count; i++) {
        if (!write && i == stop_at)
            return 1;
        if (write) {
            if (!wait_status(0x88, 0x08, 5000)) {
                if (!(tcard_inb(card, 8) & 0x81))
                    fail("write: no DRQ, status %02X", tcard_inb(card, 8));
                else if (tcard_inb(card, 8) & 1)
                    return end_status("write");
                hang("DRQ for a write");
            }
            put_sector(buf + i * 512);
        }
        if (!wait_irq(20000))
            hang(write ? "interrupt after a written sector" : "interrupt for a read sector");
        if (!end_status(write ? "write" : "read"))
            return 0;
        if (!write) {
            if (!(last_status & 8)) {
                fail("read: interrupt without DRQ, status %02X", last_status);
                return 0;
            }
            get_sector(buf + i * 512);
            got_n++;
        }
    }
    return 1;
}

/* Tekram C0h read and C1h write: 1F1 count, 1F2-5 linear sector, 1F6 drive. */
static int
lin_rw(int drive, uint32_t lba, int count, uint8_t *buf, int write)
{
    got_n = 0;
    task((uint8_t) count, (uint8_t) lba, (uint8_t) (lba >> 8), (uint8_t) (lba >> 16), (uint8_t) (lba >> 24), (uint8_t) (drive << 4),
         write ? 0xc1 : 0xc0);
    for (int i = 0; i < count; i++) {
        if (!write && i == stop_at)
            return 1;
        if (write) {
            if (!wait_status(0x88, 0x08, 5000)) {
                if (tcard_inb(card, 8) & 1)
                    return end_status("C1h");
                hang("DRQ for C1h");
            }
            put_sector(buf + i * 512);
        }
        if (strict_irq) {
            if (!wait_irq(20000))
                hang(write ? "interrupt after a C1h sector" : "interrupt for a C0h sector");
        } else if (!wait_status(0x80, 0, 20000))
            hang(write ? "end of BUSY after a C1h sector" : "end of BUSY in C0h");
        if (!end_status(write ? "C1h" : "C0h"))
            return 0;
        if (!write) {
            if (!(last_status & 8)) {
                fail("C0h: interrupt without DRQ, status %02X", last_status);
                return 0;
            }
            get_sector(buf + i * 512);
            got_n++;
        }
    }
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
    if (!no_data(0x34, 0x12, 0xcd, 0xab, 0, 0xa0, 0xa0))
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

/* Logical to physical: ld_first is the drive, ld_next the linked or mirror drive. */
static int      nlog, ld_first[4], ld_next[4];
static uint32_t phys_n[4]; /* usable sectors of the physical drives */

/* After a flush, the disks must hold what the PC wrote, and nothing else. shadow is by physical drive. */
static void
check_disk(void)
{
    long bad = 0, stray = 0;

    for (int i = 0; i < 65536; i++)
        for (node_t *n = shadow.h[i]; n; n = n->next) {
            uint8_t d[512];
            if ((int) (n->key >> 32) == fail_drive)
                continue;
            st_read(&disk, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++bad <= 5)
                fail("on disk: drive %d sector %u isn't what was written", (int) (n->key >> 32), (uint32_t) n->key);
        }
    for (int i = 0; i < 65536; i++)
        for (node_t *n = disk.h[i]; n; n = n->next) {
            uint8_t d[512];

            if (st_find(&shadow, n->key, 0))
                continue;
            st_read(&shadow, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++stray <= 5)
                fail("on disk: drive %d sector %u was written, but the PC never wrote there", (int) (n->key >> 32), (uint32_t) n->key);
        }
    if (bad > 5 || stray > 5)
        printf("        ... %ld wrong and %ld stray sectors in all\n", bad, stray);
}

/* The physical place of a logical sector. */
static int
place(int ld, uint32_t *lba)
{
    int d = ld_first[ld];

    if (!mirror && ld_next[ld] >= 0 && *lba >= phys_n[d]) {
        *lba -= phys_n[d];
        return ld_next[ld];
    }
    return d;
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
    if (!mirror && ld_next[ld] >= 0)
        r[n++] = phys_n[ld_first[ld]] - 150; /* across the link */
    r[n++] = geo_n[ld] - 4096;
    return n;
}

static int big; /* -Z */
static int extra_1in; /* -E: one command in N is followed by one that needs a buffer of its own */

/* A command that sends one sector to the PC. */
static int
one_sector(uint8_t f, uint8_t dh, uint8_t cmd, uint8_t *buf)
{
    task(f, 0, 0, 0, 0, dh, cmd);
    if (!wait_status(0x80, 0, 30000))
        hang("end of BUSY in a service command");
    if (!end_status("service command") || !(last_status & 8))
        return 0;
    get_sector(buf);
    return 1;
}

/* IDENTIFY and the setup utility's commands, which must leave the cache alone. */
static void
extra_command(void)
{
    static uint8_t b[8 * 512], w[512];
    int            k = (int) rnd(5), d = (int) rnd(4), n = (int) rnd(8) + 1;
    uint32_t       lba;

    if (k == 0) {
        if (!one_sector(0, 0xa0, 0xec, b))
            fail("IDENTIFY between other commands");
        return;
    }
    while (!phys_n[d])
        d = (d + 1) & 3;
    lba = rnd(phys_n[d] - 8);
    unlock();
    switch (k) {
        case 1: /* settings */
            if (!one_sector(0, 0xa0, 0xa8, b))
                fail("A8h");
            break;
        case 2: /* IDENTIFY of a physical drive */
            if (!one_sector((uint8_t) d, 0xa0, 0xaa, b))
                fail("AAh");
            break;
        case 3: /* the drive's buffer: write it, read it back */
            for (int i = 0; i < 512; i++)
                w[i] = (uint8_t) rnd(256);
            task((uint8_t) d, 0, 0, 0, 0, 0xa0, 0xae);
            if (!wait_status(0x88, 0x08, 5000))
                hang("DRQ for AEh");
            put_sector(w);
            if (!wait_status(0x80, 0, 20000))
                hang("end of BUSY in AEh");
            if (!one_sector((uint8_t) d, 0xa0, 0xad, b) || memcmp(b, w, 512))
                fail("AEh and ADh: the drive's buffer has other data");
            break;
        default: /* sectors straight from a drive, and back again unchanged */
            for (int wr = 0; wr < 2; wr++) {
                task((uint8_t) n, (uint8_t) lba, (uint8_t) (lba >> 8), (uint8_t) (lba >> 16), (uint8_t) (lba >> 24), (uint8_t) d,
                     wr ? 0xb3 : 0xb2);
                for (int i = 0; i < n; i++) {
                    if (wr) {
                        if (!wait_status(0x88, 0x08, 5000))
                            hang("DRQ for B3h");
                        put_sector(b + i * 512);
                    }
                    if (!wait_status(0x80, 0, 20000))
                        hang("end of BUSY in B2h or B3h");
                    if (!end_status("B2h or B3h")) {
                        fail("%s drive %d sector %u", wr ? "B3h" : "B2h", d, lba);
                        break;
                    }
                    if (!wr) {
                        get_sector(b + i * 512);
                        st_read(&disk, d, lba + (uint32_t) i, w);
                        if (memcmp(w, b + i * 512, 512))
                            fail("B2h: drive %d sector %u is wrong", d, lba + (uint32_t) i);
                    }
                }
            }
    }
    lock();
}

/* -Z: many big reads in a row from sector 0. The makers' ROMs cut these short. */
static void
big_reads(int proto)
{
    static uint8_t   buf[256 * 512];
    static const int cnt[] = { 32, 64, 128, 255, 256 };

    for (int k = 0; k < 5; k++) {
        int before = errors;
        if (proto == 2 && cnt[k] > 255)
            continue;
        for (int i = 0; i < 12 && errors == before; i++) {
            memset(buf, 0xee, sizeof(buf));
            if (!(proto == 2 ? lin_rw(0, 0, cnt[k], buf, 0) : std_rw(0, 0, cnt[k], buf, 0, proto)))
                fail("big read %d of %d sectors", i + 1, cnt[k]);
            uint32_t a = 0;
            check(place(0, &a), a, cnt[k], buf, "big read");
        }
    }
}

static void
random_io(int proto, int ops)
{
    static uint8_t     buf[256 * 512];
    int                before = errors;
    uint32_t           rd = 0, wr = 0, d0 = card->n_rd, w0 = card->n_wr, e0 = card->n_err;
    static const char *pname[] = { "CHS 20h/30h", "LBA 20h/30h", "Tekram C0h/C1h" };

    for (int i = 0; i < ops; i++) {
        uint32_t r[20];
        int      drive = (int) rnd((uint32_t) nlog);
        int      nr    = regions(drive, r);
        uint32_t base  = (only != UINT32_MAX) ? only : r[rnd((uint32_t) nr)];
        uint32_t span  = rnd(4) ? 300 : 3800;
        uint32_t lba   = base + rnd(span);
        int      n     = rnd(3) ? (int) rnd(16) + 1 : (int) rnd(64) + 1;
        int      write = rnd(5) < 2;
        int      ok, lo;

        if (proto == 0 && lba + (uint32_t) n > (uint64_t) geo_c[drive] * geo_h[drive] * geo_s[drive])
            continue;
        if (proto == 1 && (drive > 1 || lba + (uint32_t) n > 0x10000000u))
            continue;
        if (lba + (uint32_t) n > geo_n[drive])
            continue;
        if (write) {
            for (int s = 0; s < n; s++) {
                uint32_t v[2] = { lba + (uint32_t) s, 0xa5000000u | (uint32_t) (drive << 20) | (uint32_t) i };
                uint32_t a    = lba + (uint32_t) s;
                int      p    = place(drive, &a);

                for (int k = 0; k < 512; k += 8)
                    memcpy(buf + s * 512 + k, v, 8);
                st_write(&shadow, p, a, buf + s * 512);
                if (mirror && ld_next[drive] >= 0)
                    st_write(&shadow, ld_next[drive], a, buf + s * 512);
            }
            ok = proto == 2 ? lin_rw(drive, lba, n, buf, 1) : std_rw(drive, lba, n, buf, 1, proto);
            wr += (uint32_t) n;
        } else {
            int brk = 0;

            if (n > 1 && ((reset_1in && !rnd((uint32_t) reset_1in)) || (abort_1in && !rnd((uint32_t) abort_1in)))) {
                brk     = 1;
                stop_at = (int) rnd((uint32_t) n);
            }
            memset(buf, 0xee, (size_t) n * 512);
            ok = proto == 2 ? lin_rw(drive, lba, n, buf, 0) : std_rw(drive, lba, n, buf, 0, proto);
            stop_at = -1;
            for (int s = 0; s < got_n; s++) {

                uint32_t a = lba + (uint32_t) s;
                int      p = place(drive, &a);
                int      e = errors;
                /* an unwritten mirrored sector may come from either drive */
                if (mirror && !st_find(&shadow, ((uint64_t) p << 32) | a, 0)) {
                    memcpy(&lo, buf + s * 512, 4);
                    if ((uint32_t) lo == a)
                        continue;
                }
                check(p, a, 1, buf + s * 512, pname[proto]);
                if (errors != e)
                    break;
            }
            rd += (uint32_t) got_n;
            if (!ok && bad_mod) { /* only right when a bad sector was asked for */
                int hit = 0;

                int ls = card->ram[0x9c - (card->cfg.chip == TC_ST300ALI ? 0x80 : 0)]; /* it reads whole cache lines */

                for (int s = -(int) (lba % (uint32_t) ls); s < n + ls - 1; s++) {
                    uint32_t a = lba + (uint32_t) s;
                    int      p = place(drive, &a);
                    if (is_bad(p, a) && !(mirror && ld_next[drive] >= 0)) {
                        hit = 1;
                        if (s >= 0 && got_n > s && !st_find(&shadow, ((uint64_t) p << 32) | a, 0))
                            fail("sector %u is bad, but the PC got data for it", a);
                    }
                }
                if (hit) {
                    ok = 1;
                    if (got_n)
                        n_part++;
                    else
                        n_full++;
                }
            }
            if (brk && ok) {
                run_us(rnd(3) ? rnd(1200) : rnd(30));
                if (reset_1in) {
                    pc_reset();
                    n_resets++;
                } else
                    n_aborts++;
            }
        }
        if (!ok)
            fail("%s %s drive %d sector %u count %d: status %02X error %02X", pname[proto], write ? "write" : "read", drive, lba, n,
                 last_status, last_error);
        if (errors - before > 200) {
            printf("  too many errors, stopping this test\n");
            break;
        }
        if (extra_1in && !rnd((uint32_t) extra_1in))
            extra_command();
        if (!rnd(20))
            run_us(rnd(1500000)); /* idle, so write-back gets going */
    }
    flush();
    check_disk();
    if (bad_mod)
        printf("  bad sectors: %ld reads ended in an error, %ld of them after some good sectors\n", n_part + n_full, n_part);
    if (n_resets || n_aborts)
        printf("  reads broken off: %ld by a reset, %ld by a new command\n", n_resets, n_aborts);
    printf("  %-15s %s: PC read %u / wrote %u sectors; drives read %u / wrote %u, %u drive errors\n", pname[proto],
           errors == before ? "pass" : "FAIL", rd, wr, card->n_rd - d0, card->n_wr - w0, card->n_err - e0);
    if (!no_data(0, 0, 0, 0, 0, 0xa0, 0xff) || (tcard_inb(card, 1) & ~4) || tcard_inb(card, 2))
        fail("cache self-check: %02X%02X", tcard_inb(card, 2), tcard_inb(card, 1));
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


static uint8_t ee[128];

static void
rec(int off, uint32_t c, uint32_t h, uint32_t s)
{
    ee[off]     = (uint8_t) c;
    ee[off + 1] = (uint8_t) (c >> 8);
    ee[off + 2] = (uint8_t) h;
    ee[off + 3] = (uint8_t) s;
}

static void
send_config(void)
{
    uint8_t b[512] = { 0 };

    memcpy(b, ee, 128);
    task(0, 1, 0, 0, 0, 0xa0, 0xa9);
    if (!wait_status(0x88, 0x08, 5000))
        hang("DRQ for A9h");
    put_sector(b);
    if (!wait_irq(20000))
        hang("A9h");
    if (!end_status("A9h"))
        fail("A9h (write configuration) failed");
    tcard_inb(card, 7);
}

static void
start(void)
{
    uint64_t t0 = card->now;

    if (!wait_status(0x80, 0, 120000))
        hang("power-on: the card never got ready");
    run_us(500000);
    tcard_inb(card, 7);
    unlock();
    if (!no_data(0, 0, 0, 0, 0, 0xa0, 0xa2))
        fail("A2h failed");
    printf("ready after %.0f ms; status %02X; cache %u.%u MB, %u; ", (double) (card->now - t0) / (TCARD_HZ / 1000) - 500, tcard_inb(card, 7),
           tcard_inb(card, 1) / 4, tcard_inb(card, 1) % 4 * 25, tcard_inb(card, 2));
    send_config();
    if (!no_data(1, 0, 0, 0, 0, 0xa0, 0xa5))
        fail("A5h failed");
    lock();
    printf("line %u sectors, %u lines\n", card->ram[0x9c - (card->cfg.chip == TC_ST300ALI ? 0x80 : 0)], card->ram[0x86] | (card->ram[0x87] << 8));
}

static void
identify_all(void)
{
    for (int d = 0; d < nlog; d++) {
        uint8_t  b[512];
        uint16_t w[256];
        char     model[41];

        task(0, 0, 0, 0, 0, (uint8_t) (0xa0 + (d << 4)), 0xec);
        if (!wait_irq(20000))
            hang("IDENTIFY");
        if (!end_status("IDENTIFY")) {
            fail("IDENTIFY drive %d", d);
            continue;
        }
        memset(b, 0, sizeof(b));
        get_sector(b);
        for (int i = 0; i < 256; i++)
            w[i] = (uint16_t) (b[i * 2] | (b[i * 2 + 1] << 8));
        for (int i = 0; i < 20; i++) {
            model[i * 2]     = (char) (w[27 + i] >> 8);
            model[i * 2 + 1] = (char) w[27 + i];
        }
        model[40] = 0;
        printf("IDENTIFY drive %d: %.24s CHS %u/%u/%u, w49 %04X, %u sectors\n", d, model, w[1], w[3], w[6], w[49],
               w[60] | ((uint32_t) w[61] << 16));
        if (w[1] != geo_c[d] || w[3] != geo_h[d] || w[6] != geo_s[d])
            fail("IDENTIFY geometry is wrong, wanted %u/%u/%u", geo_c[d], geo_h[d], geo_s[d]);
    }
}

static void
usage(void)
{
    puts("tktest [options] IMAGE.BIN   64 KB image\n"
         "  -k N       chip: 0 TRM600C, 1 BA69C10, 2 ST300ALI (default 0)\n"
         "  -s MB,..   disk sizes in MB of 2^20 bytes (default 400)\n"
         "  -L         the setup stores big-drive (LBA) geometry\n"
         "  -g N       cache line: 0 = 0.5K .. 5 = 16K (default 3)\n"
         "  -r PAGES   cache RAM in sectors (default 2048 = 1 MB)\n"
         "  -c N       logical drive 0: 4 linked 0+1, 6 mirrored 0+2 (default single drives)\n"
         "  -u         cache off\n"
         "  -I         C0h and C1h must interrupt for every sector\n"
         "  -p LIST    protocols: c CHS, l LBA, p Tekram C0h/C1h (default clp)\n"
         "  -n N       commands per test (default 400)\n"
         "  -a SECTOR  keep all random addresses near this sector\n"
         "  -F N       physical drive N fails\n"
         "  -b N       one sector in N can't be read (-B D: only on physical drive D)\n"
         "  -R N       the PC resets the card in the middle of one read in N\n"
         "  -A N       the PC gives a new command in the middle of one read in N\n"
         "  -E N       one command in N is followed by IDENTIFY or a setup command (A8h, AAh, ADh, AEh, B2h, B3h)\n"
         "  -Z         also 12 big reads in a row from sector 0, for 32 to 256 sectors\n"
         "  -x SEED -f -i -v -l N -t MS -T MS   as in pctest");
    exit(2);
}

int
main(int argc, char **argv)
{
    static uint8_t rom[65536];
    tcard_cfg_t    cfg;
    const char    *fn = NULL, *protos = "clp";
    uint32_t       mb[4] = { 400, 0, 0, 0 }, pages = 2048, seed = 1;
    int            ops = 400, info = 0, lba = 0, line = 3, chip = 0, conf = 0, off = 0, sum = 0;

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
            case 'i': info = 1; continue;
            case 'L': lba = 1; continue;
            case 'u': off = 1; continue;
            case 'I': strict_irq = 1; continue;
            case 'Z': big = 1; continue;
            default: break;
        }
        if (++i >= argc)
            usage();
        switch (a[1]) {
            case 'k': chip = atoi(argv[i]); break;
            case 's': sscanf(argv[i], "%u,%u,%u,%u", &mb[0], &mb[1], &mb[2], &mb[3]); break;
            case 'g': line = atoi(argv[i]); break;
            case 'r': pages = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'c': conf = atoi(argv[i]); break;
            case 'p': protos = argv[i]; break;
            case 'n': ops = atoi(argv[i]); break;
            case 'a': only = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'F': fail_drive = atoi(argv[i]); break;
            case 'b': bad_mod = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'B': bad_drive = atoi(argv[i]); break;
            case 'R': reset_1in = atoi(argv[i]); break;
            case 'A': abort_1in = atoi(argv[i]); break;
            case 'E': extra_1in = atoi(argv[i]); break;
            case 'x': seed = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'l': loglev = atoi(argv[i]); break;
            case 't': trace_ms = strtod(argv[i], 0); break;
            case 'T': trace_lev = 3; trace_ms = strtod(argv[i], 0); break;
            default: usage();
        }
    }
    FILE *f = fn ? fopen(fn, "rb") : NULL;
    if (!f || fread(rom, 1, 65536, f) != 65536)
        usage();
    fclose(f);

    memset(&cfg, 0, sizeof(cfg));
    cfg.chip       = chip;
    cfg.rom        = rom;
    cfg.dram_pages = pages;
    for (int d = 0; d < 4; d++) {
        uint32_t n = mb[d] >= 131072 ? 0x0fffffff : mb[d] * 2048, c = n / 1008;
        uint32_t rh = 16, rs = 63, rc;

        cfg.drive[d].sectors = n;
        cfg.drive[d].cyls    = (uint16_t) (c > 16383 ? 16383 : c);
        cfg.drive[d].heads   = 16;
        cfg.drive[d].spt     = 63;
        snprintf(cfg.drive[d].model, 41, "TKTEST DRIVE %d", d);
        snprintf(cfg.drive[d].serial, 21, "%08d", d);
        snprintf(cfg.drive[d].fw, 9, "1.0");
        if (!n)
            continue;
        rc = c > 65535 ? 65535 : c;
        if (lba && c > 8192) {
            rh = 255;
            rc = n / 16065;
        }
        phys_n[d] = rc * rh * rs;
        rec(d * 6, rc, rh, rs);
    }
    /* logical drives: first record from conf, the rest single drives */
    static const int first[] = { 0, 2, 1, 3, 0, 2, 0, 0, 1, 1 }, next[] = { -1, -1, -1, -1, 1, 3, 2, 3, 2, 3 };
    static const int single[] = { 0, 2, 1, 3 }; /* config codes of physical drives 0..3 */
    int              used     = 0;
    for (int k = -1; k < 4; k++) {
        int      code = k < 0 ? conf : single[k], a, b, o = 0x18 + nlog * 6;
        uint32_t n, h = 16, s = 63;

        if (k < 0 && conf < 4)
            continue;
        a = first[code];
        b = next[code];
        if (!phys_n[a] || (used >> a & 1))
            continue;
        used |= 1 << a | (b >= 0 ? 1 << b : 0);
        mirror = (code >= 6) | mirror;
        n      = phys_n[a] + (b >= 0 && code < 6 ? phys_n[b] : 0);
        if (lba && n / 1008 > 8192)
            h = 255;
        rec(o, n / (h * s), h, s);
        ee[o + 4]      = (uint8_t) code;
        ld_first[nlog] = a;
        ld_next[nlog]  = b;
        geo_n[nlog]    = n / (h * s) * (h * s);
        geo_h[nlog]    = 16;
        geo_s[nlog]    = 63;
        geo_c[nlog]    = geo_n[nlog] / 1008;
        if (h == 255 && geo_c[nlog] > 16383)
            geo_c[nlog] = 16383;
        nlog++;
    }
    ee[0x54e - 0x51e] = (uint8_t) line;
    ee[0x54f - 0x51e] = (uint8_t) off;
    ee[0x555 - 0x51e] = 1;
    for (int i = 0; i < 127; i++)
        sum += ee[i];
    ee[127] = (uint8_t) (0x5a - sum);
    for (int i = 0; i < 64; i++)
        cfg.eeprom[i] = (uint16_t) (ee[i * 2] | (ee[i * 2 + 1] << 8));

    cfg.read      = cb_read;
    cfg.write     = cb_write;
    cfg.host_irq  = cb_irq;
    cfg.log       = cb_log;
    cfg.log_level = loglev;
    card          = tcard_new(&cfg);
    start();
    identify_all();
    for (const char *q = protos; !info && *q; q++) {
        if (q != protos) { /* clean disks and a clean cache */
            wipe();
            tcard_reset(card);
            irq_level = 0;
            start();
        }
        rng = seed * 2654435761u + 1;
        if (big)
            big_reads(*q == 'c' ? 0 : *q == 'l' ? 1 : 2);
        random_io(*q == 'c' ? 0 : *q == 'l' ? 1 : 2, ops);
    }
    printf("Result: %s (%d errors)\n", errors ? "FAILED" : "passed", errors);
    return errors != 0;
}
