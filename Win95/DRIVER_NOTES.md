# Windows 95/98 driver: what the cards and Windows need

From Promise's own driver, `Promise\PTIATAPI.MPD` (Sept 1995, a SCSI miniport), tests of our patched firmware in the
emulated card, and our own driver (`Driver\README.md`) in Windows 98 SE in the emulated PC. **Nothing has been on a real card.**

## Promise's driver

| | |
|---|---|
| Cards it knows | board types 20h, 21h, 41h, 43h, 45h, 50h. **Not 40h, the original DC4030VL**, which it runs as a plain CHS drive |
| Drive size | from the CHS fields of IDENTIFY, so 8.4 GB at most |
| Reads and writes | `F2h`/`F3h` with a 32-bit sector number, up to 126 sectors |
| Third and fourth drive | yes, found with `F0h/20h` |
| Which drives it looks for | those with a head count in the card's settings block (bytes 12h, 16h, 1Ah, 1Eh) |
| Shutdown | flushes the cache with `F0h/11h` |

Our BIOS fills in those head counts only when the card had no valid settings. A drive added later stays
missing from the list, and Promise's driver won't see it. A new driver should ask with `F0h/20h` instead.

## What a new driver can use

| Need | Command | Tested on all six patched firmwares |
|---|---|---|
| Find the card | `F0h/10h`: `TP` signature, board type, `L` for our firmware | pass |
| Drive details, drives 0 to 3 (0 and 1 on the DC420) | `F0h/20h` | pass |
| Read and set the cache mode | `F0h/13h` | pass |
| Read up to 128 GB, by interrupt | `F2h`, then bit 7 of 1F6h | pass, with the current firmware |
| Write up to 128 GB | `F3h` (no interrupt at the end) | pass |
| Flush at shutdown | `F0h/11h` | pass: the disk matched afterwards |
| Verify up to 128 GB, drives 0 and 1 | `40h` with LBA | pass |

## How a read says "wait for the interrupt"

- After `F2h`, a cache hit gives data at once with no interrupt. On a miss, the firmware writes a marker to 1F6h
  and interrupts when the data is there.
- **Promise's marker is `01h`**, and its driver tests bit 0. But 1F6h also holds bits 24-27 of the sector number the PC just
  wrote, so between 8 and 16 GB, 24 and 32 GB and so on, a hit looks like a miss and the driver waits forever.
  Promise's driver never gets there, because it stops at 8.4 GB.
- **Our marker is `81h`**, since 2026-12-21. Bit 7 is never part of an `F2h` address, so test that. Bit 0 is still
  set for Promise's driver. The change is in all six firmwares (item 9 in `..\FW46_CHANGES.md`).

| Test: 1200 or 1500 commands in each cache mode, four seeds per card, on all six firmwares | `01h` | `81h` |
|---|---|---|
| Testing bit 0, disks under 8 GB (Promise's way) | data passes, 24 of 24 | data passes, 24 of 24 |
| Testing bit 0, 128 GB disks | hangs, 24 of 24 | not used |
| Testing bit 7, 128 GB disks | | data passes, 24 of 24 |

**Which firmware is on the card?** Block byte 1 is `L` on all our builds, including the earlier ones without `81h`, so a driver
can't tell those apart. Use the chips with the MD5s in the current READMEs. Without `L`, it's Promise's own
firmware: test bit 0 and stay below 8 GB.

## Rules for the driver

- Write `08h` to 3F6h first. Our BIOS polls, and leaves the card's interrupts off.
- At most 255 sectors a command. Zero (256) crashes Promise's original firmware.
- Reading 1F2h three times in a row switches the card to 32-bit data. Otherwise, never do it.
- After `F2h`, take data until the card is busy without DRQ, then wait for the interrupt.
- `F3h`: send all but the last four sectors, wait for 1F2h = 0, then send the rest.
- Only status bit 0 means an error.

## Flush before any other vendor command

Found 2026-12-21 in the emulated card. While the card is writing its cache back to the disk:

| Command | What can happen | Seen on |
|---|---|---|
| `F0h/10h` (settings) | the next flush hangs and **unwritten sectors are lost** | patched 1.2, 2.3, 4.50, 4.6 and the DC420's; Promise's 2.3, 4.50, 4.6 and the DC420's |
| `F0h/02h` (drive there?) | the card's CPU crashes | 1.2 and 2.3, patched or not |
| `F0h/20h` (identify) | says yes, sends nothing, and stays busy until the write-back ends | patched 1.2, 4.50 and 4.6 (the ones tried) |

- **`F0h/11h` (flush) is always safe:** 900 of 900, with the right data on the disk each time. After it, the other commands are too.
- **So flush first.** `PCACHE.MPD` does, because DOS or the BIOS may have left unwritten sectors.
- **Our BIOS and `CACHESET.COM` do too, from V0.3 on** (`find_card` in `BIOS\pcbios.asm`). V0.1 and V0.2 read the settings first: running `CACHESET`
  right after writing files, or a very quick warm restart, could lose data.

**Other firmware faults the driver works around:**
- `F0h/20h` for a missing drive keeps the card busy for about 13 seconds. Ask `F0h/02h` first; it answers within about 10 ms.
- Patched 1.2 and 2.3 can lose the first command after a soft reset, in write-through mode. A second reset frees the card.
- Promise's own 1.2, 2.3, 4.50 and 4.6 can hang in write-through mode under random writes. The patched ones never did.

## Windows 98's side

Read from Windows 98 SE's own `SCSIPORT.PDR` and loader, and confirmed by running.

- **Relocations:** the loader takes a relocation block's address as the start of a page, but Open Watcom's linker starts the first block
  mid-page. Windows then patches the wrong places. `fixpe.pl` writes the blocks again.
- **Timers:** a new timer request is ignored while one is pending. Cancel the old one first, with time 0. Missing this made
  writes 7 times slower.
- **Access ranges** are packed at 13 bytes, not 16, so write only the first one.
- **Enums** are 32 bits. Open Watcom needs `-ei`.
- **`ScsiPortConvertUlongToPhysicalAddress`** returns its 8 bytes in EDX:EAX, which Open Watcom doesn't expect. Don't use it.
- **FindAdapter** runs after DriverEntry has returned, so nothing may point at DriverEntry's stack.
- **Going to MS-DOS mode and back** unloads and starts the driver again without a reset of the card.

## Still open

- **A real card.** Nothing here has been on one.
- **Windows' own driver.** Plain LBA commands (`20h`/`30h`) work by interrupt on drives 0 and 1, so the driver built into
  Windows 95 OSR2 and 98 may be enough for those two. It wouldn't flush the cache with `F0h/11h`. Not tried.
