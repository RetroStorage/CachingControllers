# Tekram "Green Cache" cards: 128 GB ROMs

LBA28 firmware and BIOS for the second-generation Tekram cards and their BusLogic twins. **Nothing here has run on a real card yet.** Everything below was tested in an emulator.

## Which file goes in which card

| Card | File in `ROM\` | Chip | MD5 |
|---|---|---|---|
| DC-600CF, DC-600CD, BT-510A, BT-510CD | `DC-600CF_LBA.bin` | 27C512 at U2 | 58befdbe764930469abde4b047843c01 |
| DC-600C | `DC-600C_LBA.bin` | 27C512 | 905a51ce13380ab781c378c0b8837d8e |
| DC-680CD, DC-680C, BT-410A, BT-410CD | `DC-680CD_LBA.bin` | 27C512 | 912e378b1ece21584ada5487f58411a9 |
| DC-680T | `DC-680T_LBA_U28_even.bin` | 27C256 at U28 | 5307b12626f477de37b8934eee8d2a76 |
| | `DC-680T_LBA_U26_odd.bin` | 27C256 at U26 | 1bfa6d67834f88629689df8dd9282c84 |

**Tekram's own VLB cards are a likely match, not a proven one.** `DC-680CD_LBA.bin` is made from BusLogic's V2.05, for boards with a BA69C10. Tekram's DC-680C and DC-680CD have a TRM680C, which is most likely the same chip, as the ISA cards' BA65C10 and TRM600C are. No ROM from a TRM680C card has been compared yet, so read out your own ROM first.

**Don't swap the ISA and VLB files.** The two chips have their registers at different addresses.

**The DC-680T's firmware has never run, not even in the emulator,** which doesn't have the ST300ALI chip. It has the same patches as the others. Its PC half was tested with the DC-600C's firmware. Treat it as an experiment.

The 1.x ROMs (DC-600B, DC-600T, DC-680T 1.50, DTC2277 1.40) are a different, older program and aren't covered.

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

## Bugs in Tekram's firmware, fixed here

1. The cache could link a line to itself, and then hand the PC the wrong sector. Rare, but it happens in the original ROM too.
2. Mirroring failed when the first drive of the pair died: hangs or lost data.
3. A write that missed the cache and then hit it gave no interrupt.
4. The 16K cache line never worked. The setting now acts as 8K.
5. Sectors past the end of the drive weren't refused.

## Limits

- **Two linked drives:** INT 13h and the drive's own report stop at 128 GB for the pair. The utility shows the full size.
- **A mirror with the cache off** still returns errors when the first drive fails, as in the original.
- **Low Level Format** shows only four digits of the cylinder. Don't use it on a modern drive.
- **Image copy and compare** show only the last eight digits of the sector number past 48 GB.
- **The loader that starts the BIOS isn't in the 64 KB dumps.** The test plays its part from what the code expects.

## What was tested

Each on the DC-600CF, DC-600C and DC-680CD unless noted:

- **Firmware** (`emu\tktest`): random reads and writes checked on disk, all cache line sizes, up to four 128 GB drives, linked and mirrored pairs, cache off, and one drive failing.
- **BIOS** (`emu\tkpc`): Tekram's POST and our INT 13h run on an emulated PC, on 286 and 386 paths, with upgrades from the original ROM. Also with the DC-680T's BIOS.
- **Setup utility,** by keystrokes: linking two drives; mirroring two drives, with the full copy, on the DC-600CF and DC-680CD; and editing cylinders.

## Rebuilding

- `perl src\build_tk.pl all` needs NASM and Perl. It checks the originals and stops if a patch site isn't found exactly.
- `emu\build.sh` builds the emulator. `emu\pcrun.sh < test_pc.txt` runs the BIOS tests, `emu\linktest.sh` the linked drives, and `emu\fwrun.sh IMAGE CHIP < test_fw.txt` the firmware tests.
