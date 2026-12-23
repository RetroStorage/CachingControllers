# Tekram "Green Cache" cards: 128 GB ROMs

LBA28 firmware and BIOS for the second-generation Tekram cards and their BusLogic twins. **Nothing here has run on a real card yet.** Everything below was tested in an emulator.

## Which file goes in which card

| Card | File in `ROM\` | Chip | MD5 |
|---|---|---|---|
| DC-600CF, DC-600CD, BT-510A, BT-510CD | `DC-600CF_LBA.bin` | 27C512 at U2 | 99d4b1959bf623bb25d82fadc2e16d24 |
| DC-600C | `DC-600C_LBA.bin` | 27C512 | b7d21db0856fa2e042c9add8aea745a6 |
| DC-680CD, DC-680C, BT-410A, BT-410CD | `DC-680CD_LBA.bin` | 27C512 | 79ca1917cc763878eb12965f9728e576 |
| DC-680T | `DC-680T_LBA_U28_even.bin` | 27C256 at U28 | b723f11c2bce17728fff0d2edf0c10fb |
| | `DC-680T_LBA_U26_odd.bin` | 27C256 at U26 | cff47f272c9e7061c8d2d3ea38534a72 |

**Tekram's own VLB cards are a likely match, not a proven one.** `DC-680CD_LBA.bin` is made from BusLogic's V2.05, for boards with a BA69C10. Tekram's DC-680C and DC-680CD have a TRM680C, which is most likely the same chip, as the ISA cards' BA65C10 and TRM600C are. No ROM from a TRM680C card has been compared yet, so read out your own ROM first.

**Don't swap the ISA and VLB files.** The two chips have their registers at different addresses.

**The DC-680T's firmware has never run, not even in the emulator,** which doesn't have the ST300ALI chip. It has the same patches as the others. Its PC half was tested with the DC-600C's firmware. Treat it as an experiment.

The 1.x ROMs (DC-600B, DC-600T, DC-680T 1.50, DTC2277 1.40) are a different, older program and aren't covered.

**Use only the files with these MD5s.** The builds before 2026-12-23 can damage data on the disk (fault 6 below).

## Why four files from one source

All 2.0x ROMs are the same program built for different chips, so one patch source in `src\` serves all of them. The chips' registers are at different addresses, so one ROM can't run on all of them.

## Before you install

1. Keep the original chip.
2. **Back up any drive over 4 GB.** Its geometry changes, so partitions made with the original ROM won't be readable. Drives up to 4 GB keep their geometry and data.
3. At the first start the card reports "Drive configuration is changed" and restarts once.
4. The banner shows an L after the version, such as `V2.09L`.

## What changed

- **Drives over 4 GB use LBA,** up to 128 GB each, in the card's cache, on the drive side, and in the host interface.
- **The card reports LBA to the PC,** so Windows and other systems that talk to the card directly can use it.
- **INT 13h extensions** (41h-44h, 47h, 48h) for drives over 8 GB in DOS 7 and Windows 9x. It takes 1 KB of DOS memory, as before.
- **Setup utility:** right capacities over 32 GB, and five-digit cylinder numbers.
- **Drives over 4 GB always use "Enhanced INT13 Shadowed".** The unshadowed version is in another chip and knows no LBA. "Mainboard INT13" still works as set.

- **Uncached reads stream** (not on the DC-680T): see below.

## Streaming reads

The original firmware reads everything the PC asked for from the drive, and only then starts sending it. Now each sector goes to the PC while the drive fetches the next one. The DC-680T keeps the old way, because its chip works differently and its firmware can't be tested.

Times in the emulator, DC-600CF, with a PC that takes a sector in 60 microseconds:

| Uncached read | Before | Now |
|---|---|---|
| 64 sectors, quick drive (40 microseconds between sectors): first sector | 7.7 ms | 0.8 ms |
| 64 sectors, quick drive: all | 11.5 ms | 9.3 ms |
| 64 sectors, slow drive (500 microseconds): all | 40.5 ms | 37.2 ms |
| 8 sectors, quick drive: all | 1.98 ms | 1.75 ms |
| 1 sector | 0.80 ms | 0.82 ms |

- **Cached reads are as fast as before.** They never waited for the drive.
- **The gain is limited by the chip.** It has one transfer engine for both sides, so the drive and the PC take turns. Only the drive's own time between sectors is saved.
- **The last sector of each run waits for the drive to finish without an error.** So the PC can't start a new command while the drive is still busy with the old one.
- **Bad sectors:** the PC now usually gets the good sectors before the bad one, and then the error. Before, it mostly got just the error.

## Bugs in Tekram's firmware, fixed here

1. The cache could link a line to itself, and then hand the PC the wrong sector. Rare, but it happens in the original ROM too.
2. Mirroring failed when the first drive of the pair died: hangs or lost data.
3. A write that missed the cache and then hit it gave no interrupt.
4. The 16K cache line never worked. The setting now acts as 8K.
5. Sectors past the end of the drive weren't refused.
6. **IDENTIFY and some of the setup utility's commands could destroy data.** They used a piece of the cache memory that, after a write to a new place, holds a
   cached sector. Their own data then overwrote it, and that reached the disk if the sector was still waiting to be written. V2.02 (ISA) and V2.05 do it with
   IDENTIFY. V2.06 and V2.09 fixed that, but not the commands that read, write and test a drive directly. All of them now use the spare cache line, as the
   DC-680T's V2.02 does.
7. **A read could come back short, on purpose.** After six reads in a row of 32 or more sectors from the start of a drive, the card sent only 3/5 of the data,
   without an error. That makes a benchmark look faster. It's gone, so these cards may now score lower than with Tekram's ROM.

Our own older DC-680T file also gave a garbled model name in IDENTIFY. That's fixed too.

## Limits

- **Two linked drives:** INT 13h and the drive's own report stop at 128 GB for the pair. The utility shows the full size.
- **A mirror with the cache off** still returns errors when the first drive fails, as in the original.
- **A PC that gives a new command in the middle of a read,** without a reset, gets wrong data or a hang. One that gives a command within microseconds after a reset can hang. The original ROM does the same in the emulator.
- **Low Level Format** shows only four digits of the cylinder. Don't use it on a modern drive.
- **Image copy and compare** show only the last eight digits of the sector number past 48 GB.
- **The loader that starts the BIOS isn't in the 64 KB dumps.** The test plays its part from what the code expects.

## BusLogic's drivers and LBA

From reading the code of the BT-410A/510A driver disk (`Origonal\buslogic_bt-x10a_for_rom_2.0x`). None has been run with these ROMs. All of them use the standard read and write commands, not the card's own C0h and C1h.

| Driver | LBA |
|---|---|
| Windows 95, `BTIDE.PDR` | Not when it recognizes the card's boot ROM: it then ignores LBA. In no case more than 8.4 GB. **Don't use it with a drive over 4 GB**, see below |
| OS/2, `OS2_32.ADD` | Only with `/LBA` on its line in CONFIG.SYS, only for drives on the second port, and not above 8.4 GB |
| NT 3.5, `ATDISK35.SYS` | The code is there, but the driver always turns it off. Expect 8 GB |
| Windows 3.1, `WDCTRL32.386` | No. **Don't use it with a drive over 4 GB**, see below |
| NT 3.1, NetWare | No |

**Why not over 4 GB:** these ROMs give such drives 255 heads. `WDCTRL32` halves that until it's 16 or less and gets 15, so it would read and write the wrong
sectors. `BTIDE` does the same when it recognizes the card's boot ROM. This comes from reading the code and hasn't been run.

## Tekram's 2.05, 2.06 and 2.09 compared

- **2.06 to 2.09:** the firmware is the same. Only the version text and the BIOS's INT 13h changed. It now reads and writes with the standard commands 20h and 30h instead of the card's own C0h and C1h, keeps the card's interrupt masked while it works, and turns interrupts back on later.
- **2.05 to 2.06:** cycle times for PIO modes 4 and 5 (120 and 90 ns) in the setup utility. The rest wasn't fully compared: 2.05 is BusLogic's VLB ROM and 2.06 is Tekram's ISA one, so part of the difference is the chip and the name.

## What was tested

Each on the DC-600CF, DC-600C and DC-680CD unless noted:

- **Firmware** (`emu\tktest`): random reads and writes checked on disk, all cache line sizes, up to four 128 GB drives, linked and mirrored pairs, cache off, and one drive failing.
- **Service commands:** IDENTIFY and the setup utility's commands between cached reads and writes, and repeated big reads from the start of a drive. The builds before
  2026-12-23 fail this, these pass.
- **Streaming:** bad sectors in the middle of a read, the PC resetting the card in the middle of a read, both with linked and mirrored drives; and drives with 5, 40 and 500 microseconds between sectors.
- **BIOS** (`emu\tkpc`): Tekram's POST and our INT 13h run on an emulated PC, on 286 and 386 paths, with upgrades from the original ROM. Also with the DC-680T's BIOS.
- **Setup utility,** by keystrokes: linking two drives; mirroring two drives, with the full copy, on the DC-600CF and DC-680CD; and editing cylinders.

## Rebuilding

- `perl src\build_tk.pl all` needs NASM and Perl. It checks the originals and stops if a patch site isn't found exactly.
- `emu\build.sh` builds the emulator. `emu\pcrun.sh < test_pc.txt` runs the BIOS tests, `emu\linktest.sh` the linked drives, and `emu\fwrun.sh IMAGE CHIP < test_fw.txt` the firmware tests (`test_stream.txt` has the bad sectors and resets, `test_service.txt` the service commands).
