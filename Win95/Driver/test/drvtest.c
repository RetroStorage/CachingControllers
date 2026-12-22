/*
 * drvtest - runs the driver's own source against the card's firmware on the emulated card
 * (86Box\core), without 86Box or Windows. This file plays Windows' SCSIPORT and the disks.
 *
 *   drvtest FIRMWARE.BIN [-s MB] [-d DRIVES] [-n REQUESTS] [-x SEED] [-m MODES] [-b] [-o] [-G US] [-t US]
 *     -b  bad sectors: reads of one must end with an error and the card must go on
 *     -o  Promise's own firmware: the driver must leave it alone
 *     -t  how late a timer call may be (default 10000; Windows' clock is coarse)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include "../../../86Box/core/pcard.h"
#define HOSTTEST
#include "../pcache.c"

static pcard_t *card; static uint8_t fw[32768]; static int irq_line, irq_pend, errors; static uint32_t late = 10000;
static uint32_t rng = 1; static uint32_t rnd(uint32_t n) { rng = rng * 1664525u + 1013904223u; return (uint32_t) (((uint64_t) (rng ^ rng >> 15) * n) >> 32); }
static double ms(void) { return (double) card->now / (PCARD_HZ / 1000); }

/* ---- disks: a hash of sectors; never written = made from the address */
typedef struct n { struct n *next; uint64_t key; uint8_t d[512]; } N; typedef struct { N *h[65536]; } S; static S disk, shadow;
static N *find(S *s, uint64_t k, int mk) { N **p = &s->h[(k * 0x9E3779B97F4A7C15ull) >> 48], *n; for (n = *p; n; n = n->next) if (n->key == k) return n; if (!mk) return 0; n = calloc(1, sizeof *n); n->key = k; n->next = *p; return *p = n; }
static void rd(S *s, int d, uint32_t l, uint8_t *b) { uint64_t k = (uint64_t) d << 32 | l; N *n = find(s, k, 0); if (n) memcpy(b, n->d, 512); else for (int i = 0; i < 512; i += 8) { uint32_t v[2] = { l, 0xd15c0000u | (uint32_t) d << 8 | (uint32_t) i / 8 }; memcpy(b + i, v, 8); } }
static uint32_t bad = 0xffffffff; static int bad_hits;
static int cb_read(void *c, int d, uint32_t l, uint8_t *b) { (void) c; if (l == bad) { bad_hits++; return 1; } rd(&disk, d, l, b); return 0; }
static int cb_write(void *c, int d, uint32_t l, const uint8_t *b) { (void) c; memcpy(find(&disk, (uint64_t) d << 32 | l, 1)->d, b, 512); return 0; }
static void cb_irq(void *c, int i, int level) { (void) c; (void) i; if (level && !irq_line) irq_pend = 1; irq_line = level; }
static void cb_log(void *c, int l, const char *s) { (void) c; (void) l; printf("[%9.3f] %s\n", card ? ms() : 0., s); }

/* ---- SCSIPORT */
static EXT ext; static ULONG (*entry_find)(PVOID, PVOID, PVOID, PCHAR, PPORT_CONFIGURATION_INFORMATION, PBOOLEAN); static BOOLEAN (*h_start)(PVOID, PSCSI_REQUEST_BLOCK), (*h_isr)(PVOID), (*h_init)(PVOID), (*h_reset)(PVOID, ULONG), (*h_state)(PVOID, PVOID, BOOLEAN);
static void (*tfn)(PVOID); static uint64_t tat; static int tat_on; static int done, next_ok, n_irq, n_tick, n_req, reset_calls; static uint8_t win1f2[4]; static int rd2; static uint64_t stalled;
static uint64_t entered, longest;
static void us(uint32_t n) { while (n) { uint32_t k = n > 20 ? 20 : n; pcard_run(card, k * (PCARD_HZ / 1000000)); n -= k; } if (card->cpu.stop) { char d[400]; pcard_describe(card, d, 400); printf("  CARD CPU STOPPED at %.1f ms: %s\n", ms(), d); exit(1); } }
static void bad_(const char *f, ...) { va_list a; va_start(a, f); if (++errors <= 15) { printf("  FAIL at %.1f ms: ", ms()); vprintf(f, a); puts(""); } va_end(a); }
static int reg(PUCHAR p) { uintptr_t a = (uintptr_t) p; if (a == 0x3f6) return 8; if (a >= 0x1f0 && a < 0x1f8) return (int) a - 0x1f0; bad_("port %x", (unsigned) a); return 7; }
static int widecmd;
UCHAR ScsiPortReadPortUchar(PUCHAR p) { int r = reg(p); us(1); uint8_t v = pcard_host_inb(card, r);
    if (r == 2) { if (++rd2 == 3) widecmd = 1; } else rd2 = 0;
    memmove(win1f2, win1f2 + 1, 3); win1f2[3] = (uint8_t) r; if (win1f2[0] == 2 && win1f2[1] == 8 && win1f2[2] == 8 && win1f2[3] == 2) bad_("1F2h timing register opened"); return v; }
void ScsiPortWritePortUchar(PUCHAR p, UCHAR v) { int r = reg(p); us(1); rd2 = 0; win1f2[3] = 99; if (r == 7) { widecmd = 0; if ((v == 0xf2 || v == 0xf3) && !card->hreg[2]) bad_("count 0 sent"); if (card->hstat & 0x80) bad_("command %02X to a busy card", v); } pcard_host_outb(card, r, v); }
USHORT ScsiPortReadPortUshort(PUSHORT p) { (void) p; return pcard_host_inw(card); }
static int xfer_us(void) { return 25; }  /* one sector over a fast bus */
void ScsiPortReadPortBufferUshort(PUSHORT p, PUSHORT b, ULONG n) { (void) p; for (ULONG i = 0; i < n; i++) { if (!(i & 255)) us((uint32_t) xfer_us()); b[i] = pcard_host_inw(card); } }
void ScsiPortWritePortBufferUshort(PUSHORT p, PUSHORT b, ULONG n) { (void) p; for (ULONG i = 0; i < n; i++) { if (!(i & 255)) us((uint32_t) xfer_us()); pcard_host_outw(card, b[i]); } }
void ScsiPortReadPortBufferUlong(PULONG p, PULONG b, ULONG n) { if (!widecmd) bad_("32-bit data without the three reads"); ScsiPortReadPortBufferUshort((PUSHORT) p, (PUSHORT) b, n * 2); }
void ScsiPortWritePortBufferUlong(PULONG p, PULONG b, ULONG n) { if (!widecmd) bad_("32-bit data without the three reads"); ScsiPortWritePortBufferUshort((PUSHORT) p, (PUSHORT) b, n * 2); }
void ScsiPortStallExecution(ULONG n) { us(n); stalled += n; }
void ScsiPortNotification(int k, PVOID e, ...) { va_list a; (void) e; va_start(a, e); if (k == RequestComplete) { (void) va_arg(a, void *); done++; } else if (k == NextRequest) next_ok = 1; else if (k == RequestTimerCall) { tfn = va_arg(a, void (*)(PVOID)); uint32_t t = va_arg(a, uint32_t); if (!t) tfn = 0; else if (tat_on) bad_("timer request while one is pending: Windows ignores it"); tat_on = t != 0; if (t) tat = card->now + (uint64_t) (t + rnd(late + 1)) * (PCARD_HZ / 1000000); } va_end(a); }
void ScsiPortCompleteRequest(PVOID e, UCHAR p, UCHAR t, UCHAR l, UCHAR s) { (void) e; (void) p; (void) t; (void) l; (void) s; reset_calls++; }
void ScsiPortLogError(PVOID e, PSCSI_REQUEST_BLOCK s, UCHAR p, UCHAR t, UCHAR l, ULONG c, ULONG u) { (void) e; (void) s; (void) p; (void) t; (void) l; (void) c; (void) u; }
PVOID ScsiPortGetDeviceBase(PVOID e, ULONG t, ULONG b, PHYSICAL_ADDRESS a, ULONG n, BOOLEAN io) { (void) e; (void) t; (void) b; (void) n; (void) io; return (PVOID) (uintptr_t) a.LowPart; }
void ScsiPortFreeDeviceBase(PVOID e, PVOID a) { (void) e; (void) a; }
PHYSICAL_ADDRESS ScsiPortConvertUlongToPhysicalAddress(ULONG v) { PHYSICAL_ADDRESS a = { v, 0 }; return a; }
ULONG ScsiPortInitialize(PVOID a, PVOID b, HW_INITIALIZATION_DATA *h, PVOID c) { (void) a; (void) b; (void) c; entry_find = h->HwFindAdapter; h_start = h->HwStartIo; h_isr = h->HwInterrupt; h_init = h->HwInitialize; h_reset = h->HwResetBus; h_state = h->HwAdapterState; if (h->DeviceExtensionSize != sizeof ext) bad_("extension size"); return 0; }

static void enter(void) { entered = card->now; } static void leave(void) { if (card->now - entered > longest) longest = card->now - entered; }
static void events(void) { if (irq_pend) { irq_pend = 0; n_irq++; enter(); h_isr(&ext); leave(); } if (tfn && card->now >= tat) { void (*f)(PVOID) = tfn; tfn = 0; tat_on = 0; n_tick++; enter(); f(&ext); leave(); } }
static int request(SCSI_REQUEST_BLOCK *s) { double t0 = ms(); int first = done; next_ok = 0; n_req++; s->SrbStatus = 0; enter(); h_start(&ext, s); leave(); while (done == first) { us(5); events(); if (ms() - t0 > 60000) { char d[400]; pcard_describe(card, d, 400); bad_("request %02X never ends, state %d left %u\n   %s", s->Cdb[0], ext.state, ext.left, d); exit(1); } } if (!next_ok) bad_("no NextRequest"); if (done != first + 1) bad_("completed twice"); return s->SrbStatus & 0x3f; }
static uint8_t sense[18];
static int io(int op, int t, uint32_t l, uint32_t n, uint8_t *b) { SCSI_REQUEST_BLOCK s; memset(&s, 0, sizeof s); s.TargetId = (UCHAR) t; s.Cdb[0] = (UCHAR) op; s.CdbLength = 10; s.Cdb[2] = l >> 24; s.Cdb[3] = l >> 16; s.Cdb[4] = l >> 8; s.Cdb[5] = l; s.Cdb[7] = n >> 8; s.Cdb[8] = n; s.DataBuffer = b; s.DataTransferLength = op == 0x2f ? 0 : n * 512; s.SenseInfoBuffer = sense; s.SenseInfoBufferLength = 18; memset(sense, 0, 18); return request(&s); }
static int small(int op, int t, uint8_t *b, uint32_t n) { SCSI_REQUEST_BLOCK s; memset(&s, 0, sizeof s); s.TargetId = (UCHAR) t; s.Cdb[0] = (UCHAR) op; s.Cdb[4] = (UCHAR) n; s.DataBuffer = b; s.DataTransferLength = n; s.SenseInfoBuffer = sense; s.SenseInfoBufferLength = 18; return request(&s); }
static int func(int f) { SCSI_REQUEST_BLOCK s; memset(&s, 0, sizeof s); s.Function = (UCHAR) f; return request(&s); }
static void check_disk(const char *w) { int n = 0; uint32_t at = 0; for (int i = 0; i < 65536; i++) for (N *p = shadow.h[i]; p; p = p->next) { uint8_t b[512]; rd(&disk, (int) (p->key >> 32), (uint32_t) p->key, b); if (memcmp(b, p->d, 512)) { n++; at = (uint32_t) p->key; } } if (n) bad_("%s: %d sectors not on the disk, one is %u", w, n, at); }

int main(int c, char **v)
{
    const char *f = 0, *modes = "123"; uint32_t mb = 20000, nreq = 800, gap = 0; int nd = 2, badt = 0, orig = 0, hd = 16; pcard_cfg_t g; static uint8_t buf[256 * 512], b2[256 * 512]; uint64_t totn = 0;
    for (int i = 1; i < c; i++) { if (v[i][0] != '-') { f = v[i]; continue; } char o = v[i][1]; if (o == 'b') badt = 1; else if (o == 'o') orig = 1; else { uint32_t x = (uint32_t) strtoul(v[i + 1], 0, 0); const char *str = v[++i]; if (o == 's') mb = x; if (o == 'd') nd = (int) x; if (o == 'n') nreq = x; if (o == 'x') rng = x * 7919 + 1; if (o == 'm') modes = str; if (o == 'G') gap = x; if (o == 't') late = x; } }
    FILE *h = f ? fopen(f, "rb") : 0; if (!h) { puts("drvtest FIRMWARE.BIN ... (see the top of drvtest.c)"); return 2; } fseek(h, -32768, SEEK_END); if (fread(fw, 1, 32768, h) != 32768) return 2; fclose(h);
    memset(&g, 0, sizeof g); g.fw = fw; g.simm[0] = 2048 * 1024; memset(g.eeprom, 0xff, sizeof g.eeprom); g.strap = 0x40; g.read = cb_read; g.write = cb_write; g.host_irq = cb_irq; g.log = cb_log; g.log_level = 0;
    uint32_t secs[4]; for (int d = 0; d < nd; d++) { uint64_t n = (uint64_t) mb * 2048 + (uint32_t) d * 100000; if (n > 0x0fffffff) n = 0x0fffffff; uint32_t cy = (uint32_t) (n / (hd * 63)); secs[d] = cy > 16383 ? (uint32_t) n : cy * hd * 63; g.drive[d].sectors = secs[d]; g.drive[d].cyls = (uint16_t) (cy > 16383 ? 16383 : cy); g.drive[d].heads = (uint8_t) hd; g.drive[d].spt = 63; snprintf(g.drive[d].model, 41, "TEST DRIVE NUMBER %d", d); strcpy(g.drive[d].serial, "1"); strcpy(g.drive[d].fw, "1.0"); if (orig && secs[d] > 16383u * 1008) secs[d] = 16383u * 1008; }
    card = pcard_new(&g); us(20000000); pcard_host_outb(card, 8, 0x0a); /* the PC BIOS leaves it like this */
    ULONG one = 0; BOOLEAN again; ACCESS_RANGE ar[2]; memset(ar, 0, sizeof ar); PORT_CONFIGURATION_INFORMATION pc; memset(&pc, 0, sizeof pc); pc.Length = sizeof pc; pc.AccessRanges = (void *) ar; pc.NumberOfAccessRanges = 2; ar[0].RangeStart.LowPart = 0x1f0;
    DriverEntry(0, 0); int fr = (int) entry_find(&ext, &one, 0, "", &pc, &again); if (orig) { printf("Promise firmware: %s\n", fr == SP_RETURN_FOUND ? "FAIL, taken" : "left alone"); return fr == SP_RETURN_FOUND; } if (fr != SP_RETURN_FOUND) { printf("card not found\n"); return 1; } if (pc.BusInterruptLevel != 14 || again) bad_("config"); h_init(&ext);
    printf("type %02X %s%s\n", ext.type, "LBA28", ext.wide ? ", 32-bit data" : ", 16-bit data");
    for (int d = 0; d < 4; d++) { uint8_t r[36]; int s = small(0x12, d, r, 36); if ((s == 1) != (d < nd)) bad_("inquiry %d: %d", d, s); if (s != 1) continue; r[32] = 0; if (d < nd && memcmp(r + 8, g.drive[d].model, 19)) bad_("model"); small(0x25, d, r, 8); uint32_t last = Be32(r); if (last + 1 != secs[d]) bad_("capacity %d: %u, wanted %u", d, last + 1, secs[d]); }
    /* start again and again while the card still writes: nothing may get lost */
    for (int k = 0; k < 12; k++) {
        for (int i = 0, w = 5 + (int) rnd(30); i < w; i++) { uint32_t l = 5000 + rnd(300) * 16 + (rnd(3) ? 0 : rnd(100000)), q = 1 + rnd(16); for (uint32_t j = 0; j < q * 512; j++) buf[j] = (uint8_t) rnd(256); for (uint32_t j = 0; j < q; j++) memcpy(find(&shadow, l + j, 1)->d, buf + j * 512, 512); if (io(0x2a, 0, l, q, buf) != 1) bad_("write before a restart"); }
        us(rnd(3) ? rnd(40000) : rnd(600000)); memset(&ext, 0, sizeof ext); if (entry_find(&ext, &one, 0, "", &pc, &again) != SP_RETURN_FOUND) { bad_("card not found again"); break; } h_init(&ext); check_disk("restart");
    }
    for (const char *m = modes; *m; m++) {
        int e0 = errors; n_irq = n_tick = n_req = 0; longest = 0; totn = 0; if (!Vendor(&ext, 0x13, 0, (UCHAR) (*m - '0'), 20000)) bad_("mode"); pcard_host_inb(card, 7); uint64_t t0 = card->now;
        for (uint32_t i = 0; i < nreq; i++) {
            int d = (int) rnd((uint32_t) nd), k = (int) rnd(20); uint32_t n = 1 + rnd(rnd(3) ? 16 : 128), base[6] = { 0, 262000, 16777216 - 300, secs[d] / 2, secs[d] - 4000, 16777216 + 8000000 }, l = base[rnd(6)] + rnd(rnd(3) ? 400 : 3800); if (!rnd(40)) n = 1 + rnd(250); if (l + n > secs[d]) l = secs[d] - n; totn += n;
            if (k < 8) { for (uint32_t s = 0; s < n; s++) { uint32_t w[2] = { l + s, 0xb5000000u | i }; for (int j = 0; j < 512; j += 8) memcpy(buf + s * 512 + j, w, 8); memcpy(find(&shadow, (uint64_t) d << 32 | (l + s), 1)->d, buf + s * 512, 512); } int r = io(0x2a, d, l, n, buf); if (r != 1) bad_("write %d:%u+%u: %d", d, l, n, r); }
            else if (k < 19) { memset(buf, 0xee, n * 512); int r = io(0x28, d, l, n, buf); if (r != 1) bad_("read %d:%u+%u: %d", d, l, n, r); for (uint32_t s = 0; s < n; s++) { rd(find(&shadow, (uint64_t) d << 32 | (l + s), 0) ? &shadow : &disk, d, l + s, b2); if (memcmp(b2, buf + s * 512, 512)) { bad_("wrong data %d:%u (+%u of %u)", d, l + s, s, n); break; } } }
            else if (rnd(2)) { if (io(0x2f, d, l, n, 0) != 1) bad_("verify"); } else if (io(0x28, d, secs[d] - rnd(3), 4, buf) != 4 || (sense[2] & 15) != 5) bad_("past the end");
            if (rnd(60) == 0 && func(8) != 1) bad_("flush"); if (gap) us(gap); if (!rnd(50)) for (int q = (int) rnd(300); q; q--) { us(1000); events(); }
        }
        double t = (double) (card->now - t0) / PCARD_HZ; if (func(7) != 1) bad_("shutdown flush"); check_disk("after the shutdown request");
        printf("  mode %c: %s  %d requests, %d interrupts, %d timer calls, longest call %.2f ms, %.0f KB/s\n", *m, errors == e0 ? "pass" : "FAIL", n_req, n_irq, n_tick, (double) longest / (PCARD_HZ / 1000), (double) totn / 2 / t);
        if (badt) { bad = 700000 + (uint32_t) *m * 1000; double t1 = ms(); for (uint32_t s = 0; s < 40; s++) { memset(buf + s * 512, (int) s + *m, 512); memcpy(find(&shadow, 900000 + s, 1)->d, buf + s * 512, 512); } io(0x2a, 0, 900000, 40, buf); bad_hits = 0; int r = io(0x28, 0, bad - 5, 16, buf); if (r != 4 || !bad_hits) bad_("bad sector: status %d", r); printf("  bad sector: error after %.1f s, sense key %d; ", (ms() - t1) / 1000, sense[2] & 15); r = io(0x28, 0, bad + 100, 16, buf); if (r != 1) bad_("read after the error: %d", r); func(8); check_disk("after the error"); bad = 0xffffffff; printf("the card goes on\n");
            /* Windows gives up first and resets */ bad = 800000 + (uint32_t) *m * 1000; SCSI_REQUEST_BLOCK s; memset(&s, 0, sizeof s); s.Cdb[0] = 0x28; PutBe32(s.Cdb + 2, bad - 2); s.Cdb[8] = 8; s.DataBuffer = buf; s.DataTransferLength = 4096; h_start(&ext, &s); us(500000); events(); reset_calls = 0; h_reset(&ext, 0); if (reset_calls != 1) bad_("reset"); bad = 0xffffffff; r = io(0x28, 0, 50, 16, buf); if (r != 1) bad_("read after Windows' reset: %d", r); }
    }
    for (uint32_t s = 0; s < 9; s++) { memset(buf + s * 512, 0x77, 512); memcpy(find(&shadow, 4000 + s, 1)->d, buf + s * 512, 512); } io(0x2a, 0, 4000, 9, buf); h_state(&ext, 0, 0); check_disk("back to real mode"); if (!(card->hctl & 2)) bad_("interrupts left on");
    printf("%s (%d errors)\n", errors ? "FAILED" : "passed", errors); return errors != 0;
}
