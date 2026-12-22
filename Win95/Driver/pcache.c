/*
 * PCACHE.MPD - Windows 95/98 SCSI miniport for the Promise caching IDE cards:
 * DC200, DC420, DC4030VL, DC4030VL-1, DC4030VL-2 and EIDE4030Plus.
 *
 * Up to 4 drives of up to 128 GB each. PIO only: the cards have no usable DMA.
 * It needs our patched firmware ('L' in the settings block) and leaves a card with
 * Promise's own firmware alone: that has Promise's own driver.
 *
 * How the card works (from its firmware, see ..\DRIVER_NOTES.md):
 *   F2h  read.  A cache hit gives data at once, without an interrupt. On a miss
 *               1F6h gets a marker, and the card interrupts when data is ready.
 *   F3h  write. No interrupt. All but the last 4 sectors, wait for 1F2h = 0,
 *               then the last 4.
 *   F0h  vendor commands; 1F3h answers 50h (yes) or 70h (no).
 *   1F2h counts the sectors that are not ready yet. Reads of it must never
 *        follow each other three times (32-bit data), nor come as 1F2h, 3F6h,
 *        3F6h, 1F2h (timing register), so Left() always reads 1F3h after it.
 *        Wide() reads it three times on purpose, with interrupts off.
 */
#ifdef HOSTTEST
#include "hosttest.h"
#else
#include <miniport.h>
#include <srb.h>
#include <scsi.h>
#endif

#define VERSTR          "PCACHE 0.1"

#define MAX_DRIVES      4
#define CHUNK           128             /* sectors in one command; 255 is the card's limit */
#define MAX_XFER        0x10000
#define LBA28_MAX       0x0FFFFFFFUL

#define ST_BSY          0x80
#define ST_DRDY         0x40
#define ST_DSC          0x10
#define ST_DRQ          0x08
#define ST_ERR          0x01

/* Times, in microseconds */
#define SPIN_STEP       5
#define SPIN_MAX        1000            /* longest wait for one part of a read */
#define WAIT_MAX        5000            /* longest wait for the card on the spot, then a timer. Windows
                                           calls the timer tens of ms late, and the card is often busy
                                           for a few ms after a write */
#define POLL_US         1000            /* timer between looks at the card ... */
#define SLOW_US         50000           /* ... and once it has been quiet for a while. Timer calls
                                           come late, so many short ones would add up wrong */
#define WATCH_US        500000          /* ... while an interrupt is expected */
#define STUCK_US        15000000UL      /* a card that is still busy gets a soft reset */
#define FRESH_US        3000000UL       /* the same for the first command after a soft reset */
#define MAX_TRIES       2

enum { S_IDLE, S_BEGIN, S_RDSTART, S_RDIRQ, S_WRDRQ, S_WRTAIL, S_END };

typedef struct {
    UCHAR   present, ident_lba;
    UCHAR   heads, spt;
    USHORT  cyls;
    ULONG   sectors;
    UCHAR   model[40], rev[8];
} DRIVE;

typedef struct {
    PUCHAR  io;                         /* 1F0h */
    PUCHAR  ctl;                        /* 3F6h */
    UCHAR   type;                       /* board type from the settings block */
    UCHAR   wide;                       /* 32-bit data */
    DRIVE   d[MAX_DRIVES];

    PSCSI_REQUEST_BLOCK srb;            /* the request in progress */
    UCHAR   state;
    UCHAR   op;                         /* O_* */
    UCHAR   drive;
    UCHAR   timer;                      /* a timer call is pending */
    UCHAR   tries;                      /* repeats of this command after an error */
    UCHAR   fresh;                      /* no command has ended well since a soft reset */
    ULONG   lbanow;                     /* start of the command in progress */
    ULONG   todo;                       /* sectors after it */
    ULONG   cmdn;                       /* sectors in it */
    ULONG   left;                       /* ... not transferred yet */
    PUCHAR  buf;
    ULONG   waited;                     /* time without progress */
    ULONG   period;                     /* the timer running now */
    UCHAR   key, asc;                   /* last error, for REQUEST SENSE */
    USHORT  sector[256];
} EXT;

enum { O_READ, O_WRITE, O_VERIFY, O_FLUSH };

#ifndef HOSTTEST
/* Windows' layout, as read from SCSIPORT.PDR of Windows 98. Without the compiler option -ei
   the enums are one byte and everything after DmaWidth moves. */
#define OFFSET(t, f)    ((int)&((t *)0)->f)
#define CHECK(n, x)     typedef char check_##n[(x) ? 1 : -1]
CHECK(irq,    OFFSET(PORT_CONFIGURATION_INFORMATION, BusInterruptLevel) == 0x0C);
CHECK(maxlen, OFFSET(PORT_CONFIGURATION_INFORMATION, MaximumTransferLength) == 0x18);
CHECK(ranges, OFFSET(PORT_CONFIGURATION_INFORMATION, AccessRanges) == 0x38);
CHECK(buses,  OFFSET(PORT_CONFIGURATION_INFORMATION, NumberOfBuses) == 0x40);
CHECK(caches, OFFSET(PORT_CONFIGURATION_INFORMATION, CachesData) == 0x4B);
CHECK(find,   OFFSET(HW_INITIALIZATION_DATA, HwFindAdapter) == 0x14);
CHECK(ext,    OFFSET(HW_INITIALIZATION_DATA, DeviceExtensionSize) == 0x24);
CHECK(map,    OFFSET(HW_INITIALIZATION_DATA, MapBuffers) == 0x38);
CHECK(ctl,    OFFSET(HW_INITIALIZATION_DATA, HwAdapterControl) == 0x4C);
CHECK(srb1,   OFFSET(SCSI_REQUEST_BLOCK, DataTransferLength) == 0x10);
CHECK(srb2,   OFFSET(SCSI_REQUEST_BLOCK, Cdb) == 0x30 && sizeof(SCSI_REQUEST_BLOCK) == 0x40);
#endif

/* ---- Ports --------------------------------------------------------------- */

#define In(e, r)        ScsiPortReadPortUchar((e)->io + (r))
#define Out(e, r, v)    ScsiPortWritePortUchar((e)->io + (r), (UCHAR)(v))
#define Alt(e)          ScsiPortReadPortUchar((e)->ctl)
#define Ctl(e, v)       ScsiPortWritePortUchar((e)->ctl, (v))

static UCHAR Left(EXT *e)
{
    UCHAR v = In(e, 2);
    (void)In(e, 3);
    return v;
}

/* Interrupts off and back as they were, around the three reads that switch the card to 32-bit
   data: an interrupt between them could put other port reads in the middle, as Promise's own
   driver and BIOSes know. */
#ifdef HOSTTEST
#define IntsOff()       0
#define IntsBack(f)     ((void)(f))
#else
ULONG IntsOff(void);
#pragma aux IntsOff = "pushfd" "pop eax" "cli" value [eax];
void IntsBack(ULONG);
#pragma aux IntsBack = "push eax" "popfd" parm [eax];
#endif

/* The next data, this command's, comes as 32 bits */
static void Wide(EXT *e)
{
    ULONG f = IntsOff();

    (void)In(e, 2); (void)In(e, 2); (void)In(e, 2);
    IntsBack(f);
}

static void DataIn(EXT *e, PUCHAR p, ULONG sectors)
{
    if (e->wide)
        ScsiPortReadPortBufferUlong((PULONG)e->io, (PULONG)p, sectors * 128);
    else
        ScsiPortReadPortBufferUshort((PUSHORT)e->io, (PUSHORT)p, sectors * 256);
}

static void DataOut(EXT *e, PUCHAR p, ULONG sectors)
{
    if (e->wide)
        ScsiPortWritePortBufferUlong((PULONG)e->io, (PULONG)p, sectors * 128);
    else
        ScsiPortWritePortBufferUshort((PUSHORT)e->io, (PUSHORT)p, sectors * 256);
}

static void Zero(PVOID p, ULONG n)
{
    PUCHAR c = (PUCHAR)p;
    while (n--) *c++ = 0;
}

/* ---- Commands that are waited for on the spot (start-up and shutdown) ----- */

static BOOLEAN WaitBusy(EXT *e, ULONG ms)
{
    ULONG n;
    for (n = 0; n < ms * 20; n++) {
        if (!(Alt(e) & ST_BSY)) return TRUE;
        ScsiPortStallExecution(50);
    }
    return FALSE;
}

/* F0h: sub-function "sub" with drive and parameter. TRUE = the card said yes. */
static BOOLEAN Vendor(EXT *e, UCHAR sub, UCHAR drive, UCHAR param, ULONG ms)
{
    ULONG n, idle = 0;
    UCHAR v, s;

    if (!WaitBusy(e, ms)) return FALSE;
    (void)In(e, 5);                     /* closes the timing register at 1F2h, if open */
    Out(e, 1, drive);
    Out(e, 2, param);
    Out(e, 3, 0xF3);
    Out(e, 4, 0);
    Out(e, 5, 0);
    Out(e, 6, sub);
    Out(e, 7, 0xF0);
    for (n = 0; n < ms * 20; n++) {
        v = In(e, 3);
        if (v == 0x50) return WaitBusy(e, 1000);
        if (v == 0x70) { WaitBusy(e, 1000); return FALSE; }
        s = Alt(e);
        if ((s & (ST_BSY | ST_ERR)) == ST_ERR) return FALSE;    /* an ordinary drive refuses it */
        if (s & ST_BSY) idle = 0;
        else if (++idle > 2000 * 20) return FALSE;              /* nobody there */
        ScsiPortStallExecution(50);
    }
    return FALSE;
}

/* The same with a sector to read, into e->sector */
static BOOLEAN VendorRead(EXT *e, UCHAR sub, UCHAR drive, UCHAR param, BOOLEAN wide)
{
    ULONG n;

    if (!Vendor(e, sub, drive, param, 5000)) return FALSE;
    for (n = 0; (Alt(e) & (ST_BSY | ST_DRQ)) != ST_DRQ; n++) {
        if (n > 2000 * 20) return FALSE;
        ScsiPortStallExecution(50);
    }
    ScsiPortStallExecution(100);
    if (wide) Wide(e);
    e->wide = wide;
    DataIn(e, (PUCHAR)e->sector, 1);
    e->wide = FALSE;
    return TRUE;
}

/* Does 32-bit data work? Reads the settings block both ways. */
static BOOLEAN TestWide(EXT *e)
{
    USHORT first[256];
    ULONG  i;
    BOOLEAN same = TRUE;

    if (e->type == 0x20) return FALSE;  /* the DC200 is an ISA card */
    for (i = 0; i < 256; i++) first[i] = e->sector[i];
    if (!VendorRead(e, 0x10, 0, 1, TRUE)) return FALSE;
    for (i = 0; i < 256; i++) if (first[i] != e->sector[i]) same = FALSE;
    for (i = 0; i < 256 && (Alt(e) & ST_DRQ); i++) (void)ScsiPortReadPortUshort((PUSHORT)e->io);
    return same;
}

/* "Data Transfers: 16-bit Only" in the BIOS setup: bit 8 of word 41 of the card's settings
   memory, a word only our BIOS uses (it marks it with "BL" in word 40). The DC420 has no
   settings memory. */
static BOOLEAN Only16(EXT *e)
{
    PUCHAR w = (PUCHAR)e->sector + 14;

    return e->type != 0x45 && w[80] == 0x42 && w[81] == 0x4C && (w[83] & 1);
}

static BOOLEAN FindCard(EXT *e)
{
    PUCHAR c = (PUCHAR)e->sector;

    Ctl(e, 0x0A);
    if (In(e, 7) == 0xFF) return FALSE;
    /* Write the cache out before anything else: the BIOS or DOS may have left unwritten sectors
       in it, and while the card is still writing them,
         F0h/10h (settings) can make it lose them and hang at the next flush,
         F0h/02h (drive there?) can crash firmware 1.2 and 2.3,
         F0h/20h (identify) answers yes and sends nothing.
       Promise's own firmware has the same faults. */
    Vendor(e, 0x11, 0, 0, 30000);
    (void)In(e, 7);
    if (!VendorRead(e, 0x10, 0, 1, FALSE)) return FALSE;
    if (c[12] != 'T' || c[13] != 'P' || c[1] != 'L') return FALSE;
    e->type = c[0];
    e->wide = !Only16(e) && TestWide(e);
    return TRUE;
}

static void FindDrives(EXT *e)
{
    UCHAR i, k, max = MAX_DRIVES;
    USHORT *id = e->sector;

    if (e->type == 0x45) max = 2;       /* DC420 */
    for (i = 0; i < max; i++) {
        DRIVE *d = &e->d[i];
        BOOLEAN wide = e->wide, ok;
        ULONG chs, n;

        Zero(d, sizeof *d);
        /* "Is it there?" first: identify takes 13 seconds to give up on a drive that is not */
        ok = Vendor(e, 0x02, i, 1, 5000) && VendorRead(e, 0x20, i, 0, FALSE);
        e->wide = wide;
        if (!ok || !id[1] || !id[3] || id[3] > 16 || !id[6] || id[6] > 63) continue;
        d->cyls = id[1] > 16383 ? 16383 : id[1];
        d->heads = (UCHAR)id[3];
        d->spt = (UCHAR)id[6];
        chs = (ULONG)d->cyls * d->heads * d->spt;
        n = id[60] | (ULONG)id[61] << 16;
        d->ident_lba = (id[49] & 0x200) != 0;
        d->sectors = chs;
        if (d->ident_lba && n > chs) d->sectors = n > LBA28_MAX ? LBA28_MAX : n;
        for (k = 0; k < 20; k++) { d->model[k * 2] = (UCHAR)(id[27 + k] >> 8); d->model[k * 2 + 1] = (UCHAR)id[27 + k]; }
        for (k = 0; k < 4; k++) { d->rev[k * 2] = (UCHAR)(id[23 + k] >> 8); d->rev[k * 2 + 1] = (UCHAR)id[23 + k]; }
        d->present = TRUE;
    }
}

/* Frees a card that is stuck. The firmware keeps the sectors it has not written yet. */
static void SoftReset(EXT *e)
{
    Ctl(e, 0x0C);
    ScsiPortStallExecution(50);
    Ctl(e, 0x08);
    ScsiPortStallExecution(1000);
    WaitBusy(e, 200);
    (void)In(e, 7);
    e->state = S_IDLE;
    e->fresh = TRUE;
}

/* ---- Ending a request ------------------------------------------------------ */

static void NTAPI Tick(PVOID x);

/* Windows ignores a new timer while one is pending, so a longer one, such as the watch left over
   from a read, is taken back first (time 0) */
static void StartTimer(EXT *e, ULONG us)
{
    if (e->timer) {
        if (e->period <= us) return;
        ScsiPortNotification(RequestTimerCall, e, Tick, 0);
    }
    e->timer = TRUE;
    e->period = us;
    ScsiPortNotification(RequestTimerCall, e, Tick, us);
}

static void Sense(EXT *e, UCHAR key, UCHAR asc)
{
    e->key = key;
    e->asc = asc;
}

static ULONG PutSense(EXT *e, PUCHAR p, ULONG n)
{
    UCHAR s[18];
    ULONG i;

    Zero(s, sizeof s);
    s[0] = 0x70;
    s[2] = e->key;
    s[7] = 10;
    s[12] = e->asc;
    if (n > sizeof s) n = sizeof s;
    for (i = 0; i < n; i++) p[i] = s[i];
    return n;
}

static void Finish(EXT *e, UCHAR status)
{
    PSCSI_REQUEST_BLOCK srb = e->srb;

    e->srb = NULL;
    e->state = S_IDLE;
    if (!srb) return;
    if (status == SRB_STATUS_ERROR) {
        srb->ScsiStatus = 0x02;         /* CHECK CONDITION */
        if (srb->SenseInfoBuffer && srb->SenseInfoBufferLength && !(srb->SrbFlags & SRB_FLAGS_DISABLE_AUTOSENSE)) {
            srb->SenseInfoBufferLength = (UCHAR)PutSense(e, (PUCHAR)srb->SenseInfoBuffer, srb->SenseInfoBufferLength);
            status |= SRB_STATUS_AUTOSENSE_VALID;
        }
    } else if (status == SRB_STATUS_SUCCESS) {
        srb->ScsiStatus = 0;
        e->fresh = FALSE;
    }
    srb->SrbStatus = status;
    ScsiPortNotification(RequestComplete, e, srb);
    ScsiPortNotification(NextRequest, e);
}

/* Do the command in progress once more. FALSE = it had its chances. */
static BOOLEAN Again(EXT *e)
{
    if (e->tries >= MAX_TRIES) return FALSE;
    e->tries++;
    if (e->op != O_FLUSH) {
        e->lbanow -= e->cmdn;
        e->todo += e->cmdn;
        if (e->op != O_VERIFY) e->buf -= (e->cmdn - e->left) * 512;
        e->cmdn = e->left = 0;
    }
    e->waited = 0;
    e->state = S_BEGIN;
    StartTimer(e, POLL_US);
    return TRUE;
}

/* The card reported an error */
static void Fail(EXT *e)
{
    UCHAR err = In(e, 1);

    if (Again(e)) return;
    if (err & 0x10) Sense(e, SCSI_SENSE_ILLEGAL_REQUEST, 0x21);         /* sector not found: past the end */
    else if (err & 0x40) Sense(e, SCSI_SENSE_MEDIUM_ERROR, 0x11);
    else if (err & 0x04) Sense(e, SCSI_SENSE_ABORTED_COMMAND, 0x00);
    else Sense(e, SCSI_SENSE_MEDIUM_ERROR, 0x00);
    Finish(e, SRB_STATUS_ERROR);
}

/* ---- Reads and writes -------------------------------------------------------- */

static void Issue(EXT *e)
{
    (void)In(e, 5);
    Ctl(e, 0x08);
    if (e->op == O_FLUSH) {
        Out(e, 1, 0);
        Out(e, 2, 0);
        Out(e, 3, 0xF3);
        Out(e, 4, 0);
        Out(e, 5, 0);
        Out(e, 6, 0x11);
        Out(e, 7, 0xF0);
        e->state = S_END;
        return;
    }
    e->cmdn = e->todo > CHUNK ? CHUNK : e->todo;
    e->todo -= e->cmdn;
    e->left = e->cmdn;
    Out(e, 1, e->drive);
    Out(e, 2, e->cmdn);
    Out(e, 3, e->lbanow);
    Out(e, 4, e->lbanow >> 8);
    Out(e, 5, e->lbanow >> 16);
    Out(e, 6, e->lbanow >> 24);
    Out(e, 7, e->op == O_WRITE ? 0xF3 : 0xF2);
    if (e->wide) { Wide(e); (void)In(e, 3); }
    e->lbanow += e->cmdn;
    e->state = e->op == O_WRITE ? S_WRDRQ : S_RDSTART;
}

/* DRQ is on in a read: take what is ready. FALSE = nothing came. */
static BOOLEAN Burst(EXT *e)
{
    UCHAR now, prev;
    ULONG t, n;

    now = Left(e);
    for (t = 0;; t += SPIN_STEP) {
        prev = now;
        now = Left(e);
        if (now == prev && now < e->left) break;
        if (t >= SPIN_MAX) return FALSE;
        ScsiPortStallExecution(SPIN_STEP);
    }
    n = e->left - now;
    if (e->op == O_VERIFY) {
        while (n--) DataIn(e, (PUCHAR)e->sector, 1);
    } else {
        DataIn(e, e->buf, n);
        e->buf += n * 512;
    }
    e->left = now;
    e->waited = 0;
    return TRUE;
}

/* Take the request as far as it goes. Called by StartIo, the interrupt and the timer. */
static void Run(EXT *e)
{
    ULONG spun = 0;
    UCHAR s;

    while (e->srb) {
        s = Alt(e);
        switch (e->state) {
        case S_BEGIN:
            if (s & ST_BSY) break;
            Issue(e);
            spun = 0;
            continue;

        case S_RDSTART:
        case S_RDIRQ:
            if (s & ST_DRQ) {
                if (!Burst(e)) { spun = WAIT_MAX; break; }
                spun = 0;
                if (!e->left) {
                    if (e->todo) { e->tries = 0; e->state = S_BEGIN; continue; }
                    Finish(e, SRB_STATUS_SUCCESS);
                    return;
                }
                s = Alt(e);
                e->state = (s & (ST_BSY | ST_DRQ)) == ST_BSY ? S_RDIRQ : S_RDSTART;
                if (e->state == S_RDIRQ) { StartTimer(e, WATCH_US); return; }
                continue;
            }
            if ((s & (ST_BSY | ST_ERR)) == ST_ERR) { Fail(e); return; }
            if (e->state == S_RDSTART && (In(e, 6) & 0x80)) e->state = S_RDIRQ;
            if (e->state == S_RDIRQ) { StartTimer(e, WATCH_US); return; }
            break;

        case S_WRDRQ:
            if (s & ST_BSY) break;
            if (s & ST_ERR) { Fail(e); return; }
            if ((s & (ST_DRDY | ST_DSC | ST_DRQ)) != (ST_DRDY | ST_DSC | ST_DRQ)) break;
            e->waited = 0;
            if (e->left > 4) {
                DataOut(e, e->buf, e->left - 4);
                e->buf += (e->left - 4) * 512;
                e->left = 4;
                e->state = S_WRTAIL;
                spun = 0;
                continue;
            }
            goto last;

        case S_WRTAIL:
            if (Left(e)) break;
        last:
            DataOut(e, e->buf, e->left);
            e->buf += e->left * 512;
            e->left = 0;
            e->waited = 0;
            e->state = S_END;
            spun = 0;
            continue;

        case S_END:
            if (s & ST_BSY) break;
            if (e->op == O_FLUSH) {
                s = In(e, 3);
                if (s != 0x50 && s != 0x70) break;
                Finish(e, s == 0x50 ? SRB_STATUS_SUCCESS : SRB_STATUS_ERROR);
                return;
            }
            if (s & ST_ERR) { Fail(e); return; }
            if (e->todo) { e->tries = 0; e->state = S_BEGIN; continue; }
            Finish(e, SRB_STATUS_SUCCESS);
            return;

        default:
            return;
        }
        /* Not yet: look again soon, then leave it to the timer */
        if (spun >= WAIT_MAX) {
            StartTimer(e, e->waited > SLOW_US ? SLOW_US : POLL_US);
            return;
        }
        ScsiPortStallExecution(SPIN_STEP);
        spun += SPIN_STEP;
    }
}

static void NTAPI Tick(PVOID x)
{
    EXT  *e = (EXT *)x;

    e->timer = FALSE;
    if (!e->srb) return;
    e->waited += e->period;
    if (e->waited >= (e->fresh ? FRESH_US : STUCK_US)) {
        BOOLEAN fresh = e->fresh;

        ScsiPortLogError(e, e->srb, 0, e->drive, 0, SP_INTERNAL_ADAPTER_ERROR, e->state);
        SoftReset(e);
        /* Firmware 1.2 and 2.3 can lose the first command after a soft reset. A second reset
           puts that right. The first time it is a bad sector, and trying again would only
           take another 15 seconds. */
        if (fresh && Again(e)) return;
        Sense(e, SCSI_SENSE_MEDIUM_ERROR, 0x11);
        Finish(e, SRB_STATUS_ERROR);
        return;
    }
    Run(e);
}

static BOOLEAN NTAPI Interrupt(PVOID x)
{
    EXT  *e = (EXT *)x;
    UCHAR s = In(e, 7);                 /* always: this clears the card's interrupt */

    if (!e->srb || e->state == S_IDLE) return FALSE;
    if (e->state == S_RDIRQ && (s & (ST_BSY | ST_DRQ | ST_ERR)) == 0) return TRUE;
    Run(e);
    return TRUE;
}

/* ---- SCSI commands ----------------------------------------------------------- */

static ULONG Be32(PUCHAR p)
{
    return (ULONG)p[0] << 24 | (ULONG)p[1] << 16 | (ULONG)p[2] << 8 | p[3];
}

static void PutBe32(PUCHAR p, ULONG v)
{
    p[0] = (UCHAR)(v >> 24); p[1] = (UCHAR)(v >> 16); p[2] = (UCHAR)(v >> 8); p[3] = (UCHAR)v;
}

static void Reply(PSCSI_REQUEST_BLOCK srb, PUCHAR p, ULONG n)
{
    PUCHAR b = (PUCHAR)srb->DataBuffer;
    ULONG  i;

    if (n > srb->DataTransferLength) n = srb->DataTransferLength;
    for (i = 0; i < n; i++) b[i] = p[i];
    srb->DataTransferLength = n;
}

/* Starts the request, or returns its final status */
static UCHAR Scsi(EXT *e, PSCSI_REQUEST_BLOCK srb)
{
    DRIVE *d;
    PUCHAR c = srb->Cdb;
    ULONG  lba, n;
    UCHAR  r[36], i;

    if (srb->PathId || srb->Lun || srb->TargetId >= MAX_DRIVES || !e->d[srb->TargetId].present)
        return SRB_STATUS_SELECTION_TIMEOUT;
    d = &e->d[srb->TargetId];
    Zero(r, sizeof r);

    switch (c[0]) {
    case SCSIOP_READ6:
    case SCSIOP_WRITE6:
        lba = (ULONG)(c[1] & 0x1F) << 16 | (ULONG)c[2] << 8 | c[3];
        n = c[4] ? c[4] : 256;
        e->op = c[0] == SCSIOP_READ6 ? O_READ : O_WRITE;
        goto rw;
    case SCSIOP_READ:
    case SCSIOP_WRITE:
    case SCSIOP_WRITE_VERIFY:
    case SCSIOP_VERIFY:
        lba = Be32(c + 2);
        n = (ULONG)c[7] << 8 | c[8];
        e->op = c[0] == SCSIOP_READ ? O_READ : c[0] == SCSIOP_VERIFY ? O_VERIFY : O_WRITE;
    rw:
        if (e->op != O_VERIFY && n > srb->DataTransferLength / 512) n = srb->DataTransferLength / 512;
        /* The firmware hangs on some addresses past the end, so they never reach it */
        if (lba >= d->sectors || n > d->sectors - lba) {
            Sense(e, SCSI_SENSE_ILLEGAL_REQUEST, 0x21);
            return SRB_STATUS_ERROR;
        }
        if (!n) return SRB_STATUS_SUCCESS;
        e->drive = srb->TargetId;
        e->lbanow = lba;
        e->todo = n;
        e->buf = (PUCHAR)srb->DataBuffer;
        e->state = S_BEGIN;
        return SRB_STATUS_PENDING;

    case SCSIOP_SYNCHRONIZE_CACHE:
        e->op = O_FLUSH;
        e->state = S_BEGIN;
        return SRB_STATUS_PENDING;

    case SCSIOP_INQUIRY:
        if (c[1] & 1) break;            /* no vital product data */
        r[2] = 2;                       /* SCSI-2 */
        r[3] = 2;
        r[4] = 31;
        for (i = 0; i < 24; i++) r[8 + i] = d->model[i];
        for (i = 0; i < 4; i++) r[32 + i] = d->rev[i];
        Reply(srb, r, 36);
        return SRB_STATUS_SUCCESS;

    case SCSIOP_READ_CAPACITY:
        PutBe32(r, d->sectors - 1);
        PutBe32(r + 4, 512);
        Reply(srb, r, 8);
        return SRB_STATUS_SUCCESS;

    case SCSIOP_MODE_SENSE:
        r[0] = 3;                       /* the header alone: fixed disk, not write-protected */
        Reply(srb, r, c[4] < 4 ? c[4] : 4);
        return SRB_STATUS_SUCCESS;

    case SCSIOP_REQUEST_SENSE:
        n = PutSense(e, r, sizeof r);
        Sense(e, 0, 0);
        Reply(srb, r, n);
        return SRB_STATUS_SUCCESS;

    case SCSIOP_TEST_UNIT_READY:
    case SCSIOP_REZERO_UNIT:
    case SCSIOP_SEEK6:
    case SCSIOP_SEEK:
    case SCSIOP_START_STOP_UNIT:
    case SCSIOP_MEDIUM_REMOVAL:
    case SCSIOP_RESERVE_UNIT:
    case SCSIOP_RELEASE_UNIT:
        return SRB_STATUS_SUCCESS;
    }
    Sense(e, SCSI_SENSE_ILLEGAL_REQUEST, 0x20);
    return SRB_STATUS_ERROR;
}

static BOOLEAN NTAPI ResetBus(PVOID x, ULONG path)
{
    EXT *e = (EXT *)x;

    /* Win9x may call this for a card that is only slow: a reset is for a stuck one */
    if (e->srb && !WaitBusy(e, 2)) SoftReset(e);
    e->srb = NULL;
    e->state = S_IDLE;
    ScsiPortCompleteRequest(e, (UCHAR)path, SP_UNTAGGED, SP_UNTAGGED, SRB_STATUS_BUS_RESET);
    ScsiPortNotification(NextRequest, e);
    return TRUE;
}

static BOOLEAN NTAPI StartIo(PVOID x, PSCSI_REQUEST_BLOCK srb)
{
    EXT  *e = (EXT *)x;
    UCHAR status;

    if (e->srb) {                       /* one request at a time */
        srb->SrbStatus = SRB_STATUS_BUSY;
        ScsiPortNotification(RequestComplete, e, srb);
        return TRUE;
    }
    e->srb = srb;
    e->waited = 0;
    e->tries = 0;
    switch (srb->Function) {
    case SRB_FUNCTION_EXECUTE_SCSI:
        status = Scsi(e, srb);
        break;
    case SRB_FUNCTION_FLUSH:
    case SRB_FUNCTION_SHUTDOWN:
        e->op = O_FLUSH;
        e->state = S_BEGIN;
        status = SRB_STATUS_PENDING;
        break;
    case SRB_FUNCTION_RESET_BUS:
        e->srb = NULL;
        ResetBus(e, srb->PathId);
        return TRUE;
    case SRB_FUNCTION_ABORT_COMMAND:
        status = SRB_STATUS_ABORT_FAILED;
        break;
    default:
        status = SRB_STATUS_INVALID_REQUEST;
    }
    if (status == SRB_STATUS_PENDING) Run(e);
    else Finish(e, status);
    return TRUE;
}

/* ---- Start-up and shutdown ------------------------------------------------------ */

static BOOLEAN NTAPI Initialize(PVOID x)
{
    EXT *e = (EXT *)x;

    WaitBusy(e, 5000);
    (void)In(e, 7);
    Ctl(e, 0x08);                       /* our BIOS leaves the card's interrupts off */
    return TRUE;
}

/* Windows hands the card back to real mode: write the cache out and turn interrupts off */
static BOOLEAN NTAPI AdapterState(PVOID x, PVOID ctx, BOOLEAN save)
{
    EXT *e = (EXT *)x;

    (void)ctx;
    if (!save && e->io) {
        Vendor(e, 0x11, 0, 0, 30000);
        (void)In(e, 7);
        Ctl(e, 0x0A);
    }
    return TRUE;
}

/* Not ScsiPortConvertUlongToPhysicalAddress: Windows returns the 8 bytes in EDX:EAX, and
   Open Watcom expects them somewhere else */
static PUCHAR Port(EXT *e, PPORT_CONFIGURATION_INFORMATION cfg, ULONG at, ULONG n)
{
    PHYSICAL_ADDRESS a;

    a.LowPart = at;
    a.HighPart = 0;
    return (PUCHAR)ScsiPortGetDeviceBase(e, cfg->AdapterInterfaceType, cfg->SystemIoBusNumber, a, n, TRUE);
}

static BOOLEAN TryAt(EXT *e, PPORT_CONFIGURATION_INFORMATION cfg, ULONG base)
{
    UCHAR i;

    e->io = Port(e, cfg, base, 8);
    e->ctl = Port(e, cfg, base + 0x206, 1);
    if (e->io && e->ctl && FindCard(e)) {
        FindDrives(e);
        for (i = 0; i < MAX_DRIVES; i++) if (e->d[i].present) return TRUE;
    }
    if (e->io) ScsiPortFreeDeviceBase(e, e->io);
    if (e->ctl) ScsiPortFreeDeviceBase(e, e->ctl);
    e->io = e->ctl = NULL;
    return FALSE;
}

static ULONG NTAPI FindAdapter(PVOID x, PVOID ctx, PVOID bus, PCHAR args,
                               PPORT_CONFIGURATION_INFORMATION cfg, PBOOLEAN again)
{
    EXT   *e = (EXT *)x;
    PULONG next = (PULONG)ctx;
    ULONG  base = (*cfg->AccessRanges)[0].RangeStart.LowPart;
    BOOLEAN found = FALSE;

    (void)bus; (void)args;
    *again = FALSE;
    if (base) {                         /* Windows 95 and 98: from the Device Manager entry */
        found = TryAt(e, cfg, base);
    } else {                            /* Windows NT: look */
        while (!found && *next < 2) {
            base = (*next)++ ? 0x170 : 0x1F0;
            if (base == 0x1F0 ? cfg->AtdiskPrimaryClaimed : cfg->AtdiskSecondaryClaimed) continue;
            found = TryAt(e, cfg, base);
        }
        *again = found && *next < 2;
        if (found) {
            if (base == 0x1F0) cfg->AtdiskPrimaryClaimed = TRUE;
            else cfg->AtdiskSecondaryClaimed = TRUE;
            /* Never here in Windows 95 and 98: their entries are 13 bytes apart, not 16 */
            (*cfg->AccessRanges)[0].RangeStart.LowPart = base;
            (*cfg->AccessRanges)[0].RangeLength = 8;
            (*cfg->AccessRanges)[0].RangeInMemory = FALSE;
            (*cfg->AccessRanges)[1].RangeStart.LowPart = base + 0x206;
            (*cfg->AccessRanges)[1].RangeLength = 1;
            (*cfg->AccessRanges)[1].RangeInMemory = FALSE;
        }
    }
    if (!found) return SP_RETURN_NOT_FOUND;

    if (!cfg->BusInterruptLevel || cfg->BusInterruptLevel == SP_UNINITIALIZED_VALUE)
        cfg->BusInterruptLevel = base == 0x170 ? 15 : 14;
    cfg->InterruptMode = Latched;
    cfg->MaximumTransferLength = MAX_XFER;
    cfg->AlignmentMask = 1;
    cfg->NumberOfBuses = 1;
    cfg->CachesData = TRUE;             /* asks Windows for a flush before it shuts down */
    if (cfg->Length > (ULONG)((PUCHAR)&cfg->MaximumNumberOfTargets - (PUCHAR)cfg))
        cfg->MaximumNumberOfTargets = MAX_DRIVES;
    return SP_RETURN_FOUND;
}

ULONG NTAPI DriverEntry(PVOID a, PVOID b)
{
    HW_INITIALIZATION_DATA h;
    ULONG next = 0;                     /* for Windows NT, which looks for the card before this returns */

    Zero(&h, sizeof h);
    /* Windows 95 checks this size: the structure before HwAdapterControl was added */
    h.HwInitializationDataSize = (ULONG)((PUCHAR)&h.HwAdapterControl - (PUCHAR)&h);
    h.AdapterInterfaceType = Isa;
    h.HwInitialize = Initialize;
    h.HwStartIo = StartIo;
    h.HwInterrupt = Interrupt;
    h.HwFindAdapter = FindAdapter;
    h.HwResetBus = ResetBus;
    h.HwAdapterState = AdapterState;
    h.DeviceExtensionSize = sizeof(EXT);
    h.NumberOfAccessRanges = 2;
    h.MapBuffers = TRUE;
    h.AutoRequestSense = TRUE;
    return ScsiPortInitialize(a, b, &h, &next);
}
