/*
 * pctest: run a Promise caching card's firmware from the command line and play
 * the PC's part. Every sector of the emulated disks has known contents, so any
 * read or write that goes to the wrong place is caught. See --help.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../core/pcard.h"

#define CLK_US (PCARD_HZ / 1000000)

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

static pcard_t *card;
static int      irq_level, irq_count;
static const char *dump_fn;
static uint32_t one_lba;
static int      one_n; /* -w */
static int      loglev;
static int      verbose;
static int      trace_lev = 2;
static double   trace_ms = -1; /* -t: trace card ports from this time on */
static uint16_t rom_seg_now;
static int      gap_us = 300; /* -G */
static int      fast_pc; /* -f: a PC that needs almost no time between sectors and commands */
static int      bad_n;  /* -b: one unwritten sector in N can't be read */
static int      reset_n; /* -R: a soft reset after one command in N, in the sequential test */

static int
is_bad(int drive, uint32_t lba)
{
    return bad_n && !((lba * 2654435761u >> 7) % (uint32_t) bad_n) && !st_find(&disk, ((uint64_t) drive << 32) | lba, 0);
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
    st_write(&disk, drive, lba, buf);
    return 0;
}

static void
cb_irq(void *ctx, int irq, int level)
{
    (void) ctx;
    (void) irq;
    if (level && !irq_level)
        irq_count++;
    irq_level = level;
}

static void
cb_rom(void *ctx, uint16_t seg)
{
    (void) ctx;
    rom_seg_now = seg;
}

static void
cb_log(void *ctx, int level, const char *line)
{
    (void) ctx;
    if (level <= loglev)
        printf("[%9.3f ms] %s\n", card ? (double) card->now / (PCARD_HZ / 1000) : 0.0, line);
}

/* ---- PC side ------------------------------------------------------------ */

static int      errors;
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
        pcard_describe(card, d, sizeof(d));
        printf("  card: %s\n", d);
        printf("Result: FAILED (card CPU stopped)\n");
        exit(1);
    }
}

static void
hang(const char *what)
{
    char d[400];

    pcard_describe(card, d, sizeof(d));
    fail("timeout: %s\n        %s", what, d);
    printf("Result: FAILED (card stopped answering)\n");
    exit(1);
}

static void
run_us(uint32_t us)
{
    if (trace_ms >= 0 && (double) card->now >= trace_ms * (PCARD_HZ / 1000))
        card->cfg.log_level = loglev = trace_lev;
    pcard_run(card, us * CLK_US);
}

static int
wait_status(uint8_t mask, uint8_t val, uint32_t ms)
{
    for (uint32_t i = 0; i < ms * 100; i++) {
        if ((pcard_host_inb(card, 8) & mask) == val)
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
    pcard_host_outb(card, 8, 8);
    pcard_host_outb(card, 1, feat);
    pcard_host_outb(card, 2, cnt);
    pcard_host_outb(card, 3, sec);
    pcard_host_outb(card, 4, cl);
    pcard_host_outb(card, 5, ch);
    pcard_host_outb(card, 6, dh);
    pcard_host_outb(card, 7, cmd);
    run_us(2);
}

static void
get_sector(uint8_t *buf)
{
    for (int i = 0; i < 512; i += 2) {
        uint16_t w = pcard_host_inw(card);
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
        pcard_host_outw(card, (uint16_t) (buf[i] | (buf[i + 1] << 8)));
        if (!fast_pc && !(i & 31))
            run_us(8);
    }
    run_us(100);
}

static int
end_status(const char *what)
{
    last_status = pcard_host_inb(card, 7);
    last_error  = pcard_host_inb(card, 1);
    if (last_status & 1) {
        if (verbose)
            printf("    %s: status %02X error %02X\n", what, last_status, last_error);
        return 0;
    }
    return 1;
}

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
        dh         = (uint8_t) (0xa0 | (drive << 4) | (t % geo_h[drive]));
        t /= geo_h[drive];
        l = (uint8_t) t;
        h = (uint8_t) (t >> 8);
    }
    task(0, (uint8_t) count, s, l, h, dh, write ? 0x30 : 0x20);
    for (int i = 0; i < count; i++) {
        if (write) {
            if (!wait_status(0x88, 0x08, 5000)) {
                if (!(pcard_host_inb(card, 8) & 0x81))
                    fail("write: no DRQ, status %02X", pcard_host_inb(card, 8));
                else if (pcard_host_inb(card, 8) & 1)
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
        }
    }
    return 1;
}

/* Promise F2h read, the way BIOS V4.44 does it. */
static int
f2_read(int drive, uint32_t lba, int count, uint8_t *buf)
{
    int left = count;

    task((uint8_t) drive, (uint8_t) count, (uint8_t) lba, (uint8_t) (lba >> 8), (uint8_t) (lba >> 16),
         (uint8_t) (lba >> 24), 0xf2);
    for (uint32_t spin = 0;; spin++) {
        uint8_t st = pcard_host_inb(card, 7);

        if (st & 8) {
            int now = pcard_host_inb(card, 2);
            int n   = left - now;

            if (n <= 0) {
                run_us(5);
                if (spin > 2000000)
                    hang("F2h: DRQ but no sectors counted");
                continue;
            }
            while (n--) {
                get_sector(buf);
                buf += 512;
            }
            left = now;
            if (!left)
                break;
            continue;
        }
        if (!(st & 0x80) && (st & 1))
            return end_status("F2h");
        if (spin > 2000000)
            hang("F2h read");
        run_us(10);
    }
    if (!wait_status(0x80, 0, 20000))
        hang("F2h end");
    return end_status("F2h");
}

/* Promise F3h write: up to 4 sectors, then wait for 1F2h = 0, then the rest. */
static int
f3_write(int drive, uint32_t lba, int count, const uint8_t *buf)
{
    task((uint8_t) drive, (uint8_t) count, (uint8_t) lba, (uint8_t) (lba >> 8), (uint8_t) (lba >> 16),
         (uint8_t) (lba >> 24), 0xf3);
    if (!wait_status(0x58, 0x58, 5000))
        hang("F3h DRQ");
    for (int i = 0; i < count; i++) {
        if (i == 4)
            for (int t = 0; pcard_host_inb(card, 2); t++) {
                run_us(10);
                if (t > 2000000)
                    hang("F3h: 1F2h never reached 0");
            }
        put_sector(buf + i * 512);
    }
    if (!wait_status(0x80, 0, 20000))
        hang("F3h end");
    return end_status("F3h");
}

/* Vendor F0h sub-command; answers through 1F3h = 50h (OK) or 70h. */
static int
vendor(uint8_t sub, uint8_t cnt)
{
    task(0, cnt, 0xf3, 0, 0, sub, 0xf0);
    for (int i = 0; i < 3000000; i++) {
        uint8_t v = pcard_host_inb(card, 3);

        if (v == 0x50 || v == 0x70) {
            if (!wait_status(0x80, 0, 1000))
                hang("vendor command stays BUSY");
            return v == 0x50;
        }
        run_us(10);
    }
    hang("vendor command");
    return 0;
}

static int
no_data(int drive, uint8_t cnt, uint8_t sec, uint8_t cl, uint8_t ch, uint8_t dh, uint8_t cmd)
{
    task((uint8_t) drive, cnt, sec, cl, ch, dh, cmd);
    if (!wait_irq(30000))
        hang("interrupt for a command without data");
    return end_status("command");
}

/* ---- Tests -------------------------------------------------------------- */

static const char *mode_name[] = { "?", "write-back (Turbo)", "write-through (Fast)", "cache off" };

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
            fail("%s drive %d sector %u (%u of %d): got %08X %08X, wanted %08X %08X", how, drive, lba + (uint32_t) i, i + 1,
                 count, got[0], got[1], exp[0], exp[1]);
            return;
        }
    }
}

/* After a flush, what is on the disk must be what the PC wrote, and nothing else. */
static void
check_disk(void)
{
    long bad = 0, stray = 0;

    for (int i = 0; i < 65536; i++)
        for (node_t *n = shadow.h[i]; n; n = n->next) {
            uint8_t d[512];
            st_read(&disk, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++bad <= 5)
                fail("on disk: drive %d sector %u isn't what was written", (int) (n->key >> 32), (uint32_t) n->key);
        }
    for (int i = 0; i < 65536; i++)
        for (node_t *n = disk.h[i]; n; n = n->next) {
            uint8_t d[512];

            if (st_find(&shadow, n->key, 0))
                continue;
            /* the firmware may write a sector back unchanged: its drive self-test does (LBA 1) */
            st_read(&shadow, (int) (n->key >> 32), (uint32_t) n->key, d);
            if (memcmp(d, n->data, 512) && ++stray <= 5)
                fail("on disk: drive %d sector %u was written, but the PC never wrote there", (int) (n->key >> 32),
                     (uint32_t) n->key);
        }
    if (bad > 5 || stray > 5)
        printf("        ... %ld wrong and %ld stray sectors in all\n", bad, stray);
    if (bad || stray)
        errors++;
}

static void
flush(void)
{
    /* 11h: write back everything that is still dirty. */
    if (!vendor(0x11, 0))
        fail("flush reported an error");
}

static int
init_drive(int drive)
{
    uint32_t c = geo_c[drive];

    if (drive < 2)
        return no_data(0, (uint8_t) geo_s[drive], 1, (uint8_t) c, (uint8_t) (c >> 8),
                       (uint8_t) (0xa0 | (drive << 4) | (geo_h[drive] - 1)), 0x91);
    return no_data(drive, (uint8_t) geo_s[drive], 0, (uint8_t) c, (uint8_t) (c >> 8), (uint8_t) (geo_h[drive] - 1), 0xf9);
}

static void
start(void)
{
    uint64_t t0 = card->now;

    printf("Reset ... ");
    fflush(stdout);
    if (!wait_status(0xd0, 0x50, 120000)) {
        uint16_t code = card->cpu.r[C186_DI];
        printf("\n");
        if (card->n_led > 6)
            printf("  the card is blinking its LED: error code %u\n", code);
        hang("power-on: the card never showed READY");
    }
    run_us(1000000);
    pcard_host_inb(card, 7);
    if (card->cpu.stop)
        fail("card stopped in its idle loop");
    printf("ready after %.0f ms; status %02X, RAM %u KB found, option ROM at %04X, IRQ %d, CPU at %04X\n",
           (double) (card->now - t0) / (PCARD_HZ / 1000) - 1000, pcard_host_inb(card, 7),
           pcard_peek(card, 0x610) | (pcard_peek(card, 0x611) << 8), rom_seg_now, card->irq_num, card->cpu.ip);
}

static void
identify_all(int nd)
{
    for (int d = 0; d < nd && d < 2; d++) {
        uint8_t  b[512];
        uint16_t w[256];
        char     model[41];

        task(0, 0, 0, 0, 0, (uint8_t) (0xa0 | (d << 4)), 0xec);
        if (!wait_irq(20000))
            hang("IDENTIFY");
        if (!end_status("IDENTIFY")) {
            fail("IDENTIFY drive %d", d);
            continue;
        }
        get_sector(b);
        for (int i = 0; i < 256; i++)
            w[i] = (uint16_t) (b[i * 2] | (b[i * 2 + 1] << 8));
        for (int i = 0; i < 20; i++) {
            model[i * 2]     = (char) (w[27 + i] >> 8);
            model[i * 2 + 1] = (char) w[27 + i];
        }
        model[40] = 0;
        printf("IDENTIFY drive %d: %.24s CHS %u/%u/%u, LBA %s, %u sectors\n", d, model, w[1], w[3], w[6],
               (w[49] & 0x200) ? "yes" : "no", w[60] | ((uint32_t) w[61] << 16));
        if (w[1] != geo_c[d] || w[3] != geo_h[d] || w[6] != geo_s[d])
            fail("IDENTIFY geometry is wrong");
    }
}

/*
 * The firmware's own hardware tests (vendor F0h, group 0). Test 01h's number
 * goes in the count register, its pattern in the cylinder registers:
 * 1 = task file, 2 and 3 = host engine out and in, 4 and 5 = the same for a
 * chain of 16 sectors. 02h/2 reads and writes the drive through the card.
 */
static void
selftest_engine(int n)
{
    static uint8_t buf[16 * 512];
    int            sectors = n >= 4 ? 16 : 1;
    int            write   = n & 1;
    int            ok      = 1;

    task(0, (uint8_t) n, 0xf3, 0x5a, 0xc3, 0x01, 0xf0);
    if (!wait_status(0x08, 0x08, 5000))
        hang("DRQ in an engine self-test");
    for (int i = 0; i < 16 * 512; i++)
        buf[i] = (i & 1) ? 0xc3 : 0x5a;
    if (write)
        for (int i = 0; i < sectors; i++)
            put_sector(buf + i * 512);
    else {
        memset(buf, 0, sizeof(buf));
        for (int i = 0; i < sectors; i++)
            get_sector(buf + i * 512);
        for (int i = 0; i < sectors * 512; i++)
            ok &= buf[i] == ((i & 1) ? 0xc3 : 0x5a);
    }
    for (int i = 0; i < 1000000; i++) {
        uint8_t v = pcard_host_inb(card, 3);
        if (v == 0x50 || v == 0x70) {
            ok &= v == 0x50;
            break;
        }
        run_us(10);
    }
    if (!wait_status(0x88, 0, 5000))
        hang("end of an engine self-test");
    printf("Self-test host engine %s, %2d sectors   %s\n", write ? "in " : "out", sectors, ok ? "pass" : "FAIL");
    if (!ok)
        fail("engine self-test %d", n);
}

static void
selftest(void)
{
    static const struct {
        uint8_t     sub, cnt;
        const char *name;
    } t[] = {
        { 0x00, 0, "ROM checksum"           },
        { 0x01, 1, "task file registers"    },
        { 0x02, 1, "drive present"          },
        { 0x02, 2, "drive read and write"   },
    };

    for (unsigned i = 0; i < sizeof(t) / sizeof(t[0]); i++) {
        int ok = vendor(t[i].sub, t[i].cnt);
        printf("Self-test %-29s %s\n", t[i].name, ok ? "pass" : "FAIL");
        if (!ok)
            fail("self-test %s", t[i].name);
    }
    for (int n = 2; n <= 5; n++)
        selftest_engine(n);
}

static void
config_block(void)
{
    uint8_t b[512];

    task(0, 0, 0xf3, 0, 0, 0x10, 0xf0);
    if (!wait_status(0x88, 0x08, 5000))
        hang("get configuration");
    get_sector(b);
    printf("Configuration block: type %02X, firmware %u.%u, BIOS select %u, IRQ select %u, cache mode %u, RAM %u KB, flags %02X\n", b[0],
           b[3], b[4], b[5], b[6], b[7], b[8] | (b[9] << 8), b[11]);
    if (verbose)
        for (int i = 0; i < 128; i++)
            printf("%02X%s", b[i], (i & 15) == 15 ? "\n" : " ");
}

/* Regions to test: where the LBA limits are. */
static int
regions(int drive, uint32_t *r)
{
    static const uint32_t at[] = { 0,        0x7ff00,   0xfff00, 0xffff00, 16383u * 16 * 63 - 256, 0x1ffff00, 0x3ffff00,
                                   0x7ffff00 };
    int                   n    = 0;

    for (unsigned i = 0; i < sizeof(at) / sizeof(at[0]); i++)
        if (at[i] + 4096 < geo_n[drive])
            r[n++] = at[i];
    r[n++] = geo_n[drive] - 4096;
    return n;
}

/*
 * Random reads and writes, checked against the shadow. Addresses stay in a few
 * windows so that the cache gets hits, and the same offsets are used in each
 * window so that addresses 256 MB, 8 GB and so on apart collide if tags are cut.
 */
static void
random_io(int mode, int proto, int ops, int nd, uint32_t only)
{
    static uint8_t buf[256 * 512];
    int            before = errors;
    uint32_t       rd = 0, wr = 0, d0 = card->n_drive_rd, w0 = card->n_drive_wr, e0 = card->n_drive_err;
    static const char *pname[] = { "CHS 20h/30h", "LBA 20h/30h", "Promise F2h/F3h" };

    /* Promise bug, 1.2 to 4.6: a write across a 128 MB boundary hangs unless an
       earlier one ended in the last 16 sectors of a 128 MB band. Do one first. */
    for (int d = 0; !one_n && d < nd && d < (proto < 2 ? 2 : 4); d++) {
        static uint8_t b[512];

        st_write(&shadow, d, 0x3ffff, b);
        if (!(proto == 2 ? f3_write(d, 0x3ffff, 1, b) : std_rw(d, 0x3ffff, 1, b, 1, proto)))
            fail("the first write failed");
    }
    if (one_n) {
        static uint8_t b[256 * 512];

        for (int s = 0; s < one_n; s++)
            st_write(&shadow, 0, one_lba + (uint32_t) s, b + s * 512);
        if (!(proto == 2 ? f3_write(0, one_lba, one_n, b) : std_rw(0, one_lba, one_n, b, 1, proto)))
            fail("the single write failed");
        flush();
        printf("  single write done and flushed\n");
    }
    for (int i = 0; i < ops; i++) {
        uint32_t r[16];
        int      drive = (int) rnd((uint32_t) nd);
        int      nr    = regions(drive, r);
        uint32_t base  = (only != UINT32_MAX) ? only : r[rnd((uint32_t) nr)];
        uint32_t span  = rnd(4) ? 300 : 3800;
        uint32_t lba   = base + rnd(span);
        int      n     = rnd(3) ? (int) rnd(16) + 1 : (int) rnd(64) + 1;
        int      write = rnd(5) < 2;
        int      ok;

        if (proto == 0 && lba + (uint32_t) n > geo_c[drive] * geo_h[drive] * geo_s[drive])
            continue; /* CHS can't reach it */
        if (proto < 2 && drive > 1)
            drive &= 1;
        if (lba + (uint32_t) n > geo_n[drive])
            continue;
        if (write) {
            for (int s = 0; s < n; s++) {
                uint32_t v[2] = { lba + (uint32_t) s, 0xa5000000u | (uint32_t) i };
                for (int k = 0; k < 512; k += 8)
                    memcpy(buf + s * 512 + k, v, 8);
            }
            for (int s = 0; s < n; s++)
                st_write(&shadow, drive, lba + (uint32_t) s, buf + s * 512);
            ok = proto == 2 ? f3_write(drive, lba, n, buf) : std_rw(drive, lba, n, buf, 1, proto);
            wr += (uint32_t) n;
        } else {
            memset(buf, 0xee, (size_t) n * 512);
            ok = proto == 2 ? f2_read(drive, lba, n, buf) : std_rw(drive, lba, n, buf, 0, proto);
            if (ok)
                check(drive, lba, n, buf, pname[proto]);
            rd += (uint32_t) n;
        }
        if (!ok)
            fail("%s %s drive %d sector %u count %d: status %02X error %02X", pname[proto], write ? "write" : "read", drive, lba, n,
                 last_status, last_error);
        if (errors - before > 200) {
            printf("  too many errors, stopping this test\n");
            break;
        }
        if (!rnd(20))
            run_us(rnd(1500000)); /* idle, so write-back gets going */
    }
    flush();
    check_disk();
    printf("  %-20s %-16s %s: PC read %u / wrote %u sectors; drive read %u / wrote %u, %u drive errors%s\n", mode_name[mode],
           pname[proto], errors == before ? "pass" : "FAIL", rd, wr, card->n_drive_rd - d0, card->n_drive_wr - w0,
           card->n_drive_err - e0, "");
}

/*
 * Several files read from start to end at the same time, with other work in between, for the read-ahead:
 * writes just ahead of a reader, random reads, pauses, readers that run into the end of the disk,
 * bad sectors (-b) and soft resets (-R).
 */
static void
seq_io(int mode, int proto, int ops, int nd)
{
    static const char *pname[] = { "CHS 20h/30h", "LBA 20h/30h", "Promise F2h/F3h" };
    static uint8_t     buf[256 * 512];
    struct {
        int      drive, n, left;
        uint32_t lba;
    } s[3]           = { 0 };
    int      before  = errors, cur = 0, burst = 0, nbad = 0, nrst = 0;
    uint32_t rd = 0, wr = 0, d0 = card->n_drive_rd, e0 = card->n_drive_err;

    for (int i = 0; i < ops && errors - before < 200; i++) {
        uint32_t top, lba;
        int      n, drive, ok;

        if (burst-- <= 0) {
            cur   = (int) rnd(3);
            burst = (int) rnd(24) + 1;
        }
        if (s[cur].left <= 0) {
            s[cur].drive = (int) rnd((uint32_t) (proto < 2 && nd > 2 ? 2 : nd));
            s[cur].n     = rnd(4) ? 1 << rnd(6) : (int) rnd(64) + 1;
            s[cur].left  = (int) rnd(60) + 4;
            top          = proto ? geo_n[s[cur].drive] : geo_c[s[cur].drive] * geo_h[s[cur].drive] * geo_s[s[cur].drive];
            if (rnd(4)) {
                uint32_t r[16];
                int      nr = regions(s[cur].drive, r);

                s[cur].lba = r[rnd((uint32_t) nr)] + rnd(3000);
            } else
                s[cur].lba = top - rnd(400) - 1; /* it will run into the end */
        }
        drive = s[cur].drive;
        lba   = s[cur].lba;
        n     = s[cur].n;
        top   = proto ? geo_n[drive] : geo_c[drive] * geo_h[drive] * geo_s[drive];
        if (lba >= top) {
            s[cur].left = 0;
            continue;
        }
        if (lba + (uint32_t) n > top)
            n = (int) (top - lba);
        ok = 1;
        for (int k = 0; k < n; k++)
            ok &= !is_bad(drive, lba + (uint32_t) k);
        if (!ok) { /* Promise's own firmware stops after a failed read. Only the read-ahead may meet these */
            nbad++;
            s[cur].lba += (uint32_t) n;
            s[cur].left--;
            continue;
        }
        if (!rnd(6)) { /* a write around or just ahead of the reader */
            uint32_t w  = lba + rnd(48);
            int      wn = (int) rnd(20) + 1;

            if (w + (uint32_t) wn <= top) {
                for (int k = 0; k < wn; k++) {
                    uint32_t v[2] = { w + (uint32_t) k, 0x5e000000u | (uint32_t) i };
                    for (int j = 0; j < 512; j += 8)
                        memcpy(buf + k * 512 + j, v, 8);
                    st_write(&shadow, drive, w + (uint32_t) k, buf + k * 512);
                }
                if (!(proto == 2 ? f3_write(drive, w, wn, buf) : std_rw(drive, w, wn, buf, 1, proto)))
                    fail("%s write drive %d sector %u count %d: status %02X error %02X", pname[proto], drive, w, wn, last_status, last_error);
                wr += (uint32_t) wn;
            }
        }
        memset(buf, 0xee, sizeof(buf));
        ok = proto == 2 ? f2_read(drive, lba, n, buf) : std_rw(drive, lba, n, buf, 0, proto);
        if (ok)
            check(drive, lba, n, buf, pname[proto]);
        else
            fail("%s read drive %d sector %u count %d: status %02X error %02X", pname[proto], drive, lba, n, last_status, last_error);
        if (ok && !rnd(12)) { /* the same read again, later: the card sends the same buffers without a look at them */
            run_us(rnd(30000));
            memset(buf, 0xee, sizeof(buf));
            ok = proto == 2 ? f2_read(drive, lba, n, buf) : std_rw(drive, lba, n, buf, 0, proto);
            if (ok)
                check(drive, lba, n, buf, "repeated read");
            else
                fail("repeated read failed: status %02X error %02X", last_status, last_error);
        }
        rd += (uint32_t) n;
        s[cur].lba += (uint32_t) n;
        s[cur].left--;
        if (!rnd(3))
            run_us(rnd(12000));
        else if (!rnd(40))
            run_us(rnd(1500000));
        if (reset_n && !rnd((uint32_t) reset_n)) {
            run_us(rnd(3000));
            pcard_host_outb(card, 8, 0x0c);
            run_us(50);
            pcard_host_outb(card, 8, 8);
            run_us(10);
            if (!wait_status(0xd0, 0x50, 31000))
                hang("a soft reset");
            for (int d = 0; d < nd; d++)
                if (!init_drive(d))
                    fail("set geometry after a reset, drive %d", d);
            nrst++;
        }
    }
    bad_n = 0;
    flush();
    check_disk();
    printf("  %-20s %-16s %s: PC read %u / wrote %u sectors, %d reads left out for a bad sector, %d resets; drive read %u, %u drive errors\n",
           mode_name[mode], pname[proto], errors == before ? "pass" : "FAIL", rd, wr, nbad, nrst, card->n_drive_rd - d0,
           card->n_drive_err - e0);
}

/* -S: how long the PC takes to read 1 MB from start to end, in ms. */
static void
speed(int proto)
{
    static const char *pname[] = { "CHS", "LBA", "F2h" };
    static uint8_t     buf[256 * 512];
    static const int   gaps[] = { 50, 300, 1500, 5000 };
    static uint32_t    at     = 300000;

    printf("  %s: sectors per read, then ms for 2048 sectors with", pname[proto]);
    for (unsigned g = 0; g < 4; g++)
        printf(" %5d", gaps[g]);
    printf(" us between reads (the PC's own time taken off)\n");
    for (int n = 1; n <= 128; n *= n == 1 ? 4 : 2) {
        printf("    %3d ", n);
        for (unsigned g = 0; g < 4; g++) {
            uint64_t t;

            gap_us = gaps[g];
            at += 5000;
            for (int i = 0; i < 4; i++)
                proto == 2 ? f2_read(0, at + (uint32_t) (i * n), n, buf) : std_rw(0, at + (uint32_t) (i * n), n, buf, 0, proto);
            t = card->now;
            for (int i = 4; i < 4 + 2048 / n; i++)
                if (!(proto == 2 ? f2_read(0, at + (uint32_t) (i * n), n, buf) : std_rw(0, at + (uint32_t) (i * n), n, buf, 0, proto)))
                    fail("speed test read");
            printf("  %7.1f", (double) (card->now - t) / (PCARD_HZ / 1000) - gaps[g] / 1000.0 * (2048 / n));
        }
        printf("\n");
    }
}

/* Start each random test from clean disks and a clean cache. */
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

static void
geometry(uint32_t sectors, int d, uint32_t heads, uint32_t spt)
{
    uint32_t c = sectors / (heads * spt);

    geo_n[d] = sectors;
    geo_h[d] = heads;
    geo_s[d] = spt;
    geo_c[d] = c > 16383 ? 16383 : c;
}

static int
load(const char *fn, uint8_t *buf, long want)
{
    FILE *f = fopen(fn, "rb");
    long  n;

    if (!f) {
        perror(fn);
        return 0;
    }
    fseek(f, 0, SEEK_END);
    n = ftell(f);
    fseek(f, n > want ? n - want : 0, SEEK_SET); /* code sits at the top of larger chips */
    n = (long) fread(buf, 1, (size_t) want, f);
    fclose(f);
    return n == want;
}

static void
usage(void)
{
    puts("pctest [options] IMAGE.BIN            32 KB firmware image\n"
         "pctest [options] EVEN.BIN ODD.BIN     EPROM pair (the top 16 KB of each is used)\n"
         "  -s MB        disk size in MB of 2^20 bytes (default 400; up to 131071)\n"
         "  -g H/S       disk heads/sectors (default 16/63)\n"
         "  -d N         number of drives, 1 to 4 (default 1)\n"
         "  -r KB[,KB]   RAM banks: 512, 2048 or 8192 (default 2048)\n"
         "  -m LIST      cache modes: 1 write-back, 2 write-through, 3 off (default 123)\n"
         "  -p LIST      protocols: c CHS, l LBA, p Promise F2h/F3h (default clp)\n"
         "  -n N         commands per test (default 400)\n"
         "  -a SECTOR    keep all random addresses near this sector\n"
         "  -D FILE      save the card's low 512 KB of RAM there after the set-up\n"
         "  -w LBA,N     before each random test, one write of N sectors at LBA\n"
         "  -x SEED      random seed (default 1)\n"
         "  -q           sequential readers with writes, pauses and disk ends, not random reads and writes\n"
         "  -b N         with -q: one sector in N can't be read. The PC skips those\n"
         "  -R N         with -q: a soft reset after one read in N\n"
         "  -S           time sequential reads instead\n"
         "  -G US        the PC's time between two commands (default 300)\n"
         "  -f           an unrealistically fast PC (finds races in the firmware)\n"
         "  -i           stop after reset, IDENTIFY and self-tests\n"
         "  -l N         log: 1 commands, 2 every card port\n"
         "  -t MS        log every card port from this emulated time on\n"
         "  -T MS        the same, and every card instruction\n"
         "  -v           show every error");
    exit(2);
}

int
main(int argc, char **argv)
{
    static uint8_t fw[32768], half[2][16384];
    pcard_cfg_t    cfg;
    const char    *files[2] = { 0 };
    int            nf = 0, nd = 1, ops = 400, info = 0, seq = 0, bads = 0;
    uint32_t       mb = 400, heads = 16, spt = 63, r0 = 2048, r1 = 0, only = UINT32_MAX, seed = 1;
    const char    *modes = "123", *protos = "clp";

    setvbuf(stdout, NULL, _IONBF, 0);
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];

        if (a[0] != '-') {
            if (nf == 2)
                usage();
            files[nf++] = a;
            continue;
        }
        if (a[1] == 'v') {
            verbose = 1;
            continue;
        }
        if (a[1] == 'f') {
            fast_pc = 1;
            continue;
        }
        if (a[1] == 'q') {
            seq = 1;
            continue;
        }
        if (a[1] == 'S') {
            seq = 2;
            continue;
        }
        if (a[1] == 'i') {
            info = 1;
            continue;
        }
        if (++i >= argc)
            usage();
        switch (a[1]) {
            case 's': mb = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'g': if (sscanf(argv[i], "%u/%u", &heads, &spt) != 2) usage(); break;
            case 'd': nd = atoi(argv[i]); break;
            case 'r': r1 = 0; if (sscanf(argv[i], "%u,%u", &r0, &r1) < 1) usage(); break;
            case 'm': modes = argv[i]; break;
            case 'p': protos = argv[i]; break;
            case 'n': ops = atoi(argv[i]); break;
            case 'a': only = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'D': dump_fn = argv[i]; break;
            case 'w': if (sscanf(argv[i], "%u,%d", &one_lba, &one_n) != 2) usage(); break;
            case 'b': bads = atoi(argv[i]); break;
            case 'R': reset_n = atoi(argv[i]); break;
            case 'G': gap_us = atoi(argv[i]); break;
            case 'x': seed = (uint32_t) strtoul(argv[i], 0, 0); break;
            case 'l': loglev = atoi(argv[i]); break;
            case 't': trace_ms = strtod(argv[i], 0); break;
            case 'T': trace_lev = 3; trace_ms = strtod(argv[i], 0); break;
            default: usage();
        }
    }
    if (!nf || nd < 1 || nd > 4 || mb > 131071)
        usage();
    if (nf == 1) {
        if (!load(files[0], fw, 32768)) {
            fprintf(stderr, "%s: need a 32 KB image\n", files[0]);
            return 2;
        }
    } else {
        for (int k = 0; k < 2; k++)
            if (!load(files[k], half[k], 16384)) {
                fprintf(stderr, "%s: need at least 16 KB\n", files[k]);
                return 2;
            }
        for (int i = 0; i < 16384; i++) {
            fw[i * 2]     = half[0][i];
            fw[i * 2 + 1] = half[1][i];
        }
    }
    printf("Firmware type %02X version %u.%u\n", fw[0x40], fw[0x41], fw[0x42]);

    memset(&cfg, 0, sizeof(cfg));
    cfg.fw      = fw;
    cfg.simm[0] = r0 * 1024;
    cfg.simm[1] = r1 * 1024;
    memset(cfg.eeprom, 0xff, sizeof(cfg.eeprom));
    for (int d = 0; d < nd; d++) {
        geometry(mb * 2048, d, heads, spt);
        cfg.drive[d].sectors = geo_n[d];
        cfg.drive[d].cyls    = (uint16_t) geo_c[d];
        cfg.drive[d].heads   = (uint8_t) heads;
        cfg.drive[d].spt     = (uint8_t) spt;
        snprintf(cfg.drive[d].model, 41, "PCTEST DRIVE %d", d);
        snprintf(cfg.drive[d].serial, 21, "%08d", d);
        snprintf(cfg.drive[d].fw, 9, "1.0");
    }
    cfg.read      = cb_read;
    cfg.write     = cb_write;
    cfg.host_irq  = cb_irq;
    cfg.rom_seg   = cb_rom;
    cfg.log       = cb_log;
    cfg.log_level = loglev;

    cfg.strap     = 0x40; /* 4.6: primary controller, IRQ 14 */

    card = pcard_new(&cfg);
    if (card) /* RAM holds garbage at power-on */
        for (uint32_t i = 0, g = 0x1234567u ^ rng; i < card->ram_size; i++) {
            g            = g * 1103515245u + 12345u;
            card->ram[i] = (uint8_t) (g >> 16);
        }
    start();
    selftest();
    pcard_reset(card); /* the engine self-tests use RAM that holds the cache tables on cards over 4 MB */
    start();
    config_block();
    identify_all(nd);
    for (int d = 0; d < nd; d++)
        if (!init_drive(d))
            fail("set geometry, drive %d", d);

    if (dump_fn) {
        FILE *f = fopen(dump_fn, "wb");
        if (f) {
            fwrite(card->ram, 1, 0x80000, f);
            fclose(f);
        }
    }
    for (const char *m = modes; !info && *m; m++) {
        int mode = *m - '0';

        if (mode < 1 || mode > 3)
            usage();
        for (const char *q = protos; *q; q++) {
            int proto = *q == 'c' ? 0 : *q == 'l' ? 1 : 2;

            if (fw[0x41] >= 4 || fw[0x40] == 0x20) /* on 1.2 and 2.3 command 13h leaves old data in the cache */
                wipe();
            rng = seed * 2654435761u + 1;
            if (!vendor(0x13, (uint8_t) mode)) /* also empties the cache */
                fail("set cache mode %d", mode);
            bad_n = bads;
            if (seq == 2)
                speed(proto);
            else if (seq)
                seq_io(mode, proto, ops, nd);
            else
                random_io(mode, proto, ops, nd, only);
            bad_n = 0;
        }
    }
    printf("Result: %s (%d errors)\n", errors ? "FAILED" : "passed", errors);
    return errors != 0;
}
