# ATronics VL-CACHE (DTC DTC2177): 128 GB ROMs

LBA28 firmware 4.30 and BIOS 1.20 for the VLB card with the IDEC-2020L chip. **Nothing here has run on a real card yet.** Everything below was tested in an emulator that we wrote from what the original firmware expects of the chip.

| File in `ROM\` | Replaces | Size | MD5 |
|---|---|---|---|
| `VL-CACHE_FW_4.30_LBA.bin` | the card's firmware (4.21) | 32 KB | c07d52028cd400a2b0af729aaca336f7 |
| `VL-CACHE_BIOS_1.20_LBA.bin` | the PC's BIOS on the card (V.1.10) | 16 KB | b8de675a0b7121c61d47930c9b9f3e6b |

These are for the VL-CACHE only. The VL-CACHE+ (DTC2277) probably has the same chip, but we've never seen its ROMs.

## Before you install

1. Keep both original chips.
2. **Back up any drive over 2 GB (4096 cylinders).** Its geometry changes to 255 heads, so partitions made with the original BIOS won't be readable. This counts for a linked pair as a whole. Smaller drives keep their geometry and data.
3. **If hot fix is on, back up and set it up again** in the setup ("Initialize hot fix area"), for any drive over 8 GB. The reserved area is in another place there.
4. Burn both. One new chip with one old one works too, but only as far as the original did.
5. The start-up screen shows V.1.20, and "LBA" with the size behind each drive over 2 GB. The setup's main menu shows firmware 4.30 and BIOS 1.20.

## What's new

- **Drives up to 128 GB each.** Over 8 GB the card uses LBA with the drive. Smaller drives get CHS, as before.
- **The PC can use LBA** with the normal read, write and verify commands. IDENTIFY now describes the card's drive C or D, with its size and LBA, and nothing that the card can't do. The original passed on what the drive said.
- **INT 13h extensions** (AH=41h-44h, 47h, 48h) for drives over 8 GB in DOS 7 and Windows 9x. The BIOS takes 2 KB of DOS memory, as before.
- **The "flush cache" command** (E7h) works.
- **No more benchmark trick:** the original cut some repeated reads short to look faster.

## Bugs in the original, fixed here

**In the BIOS** (fixed with any firmware):

1. Whether newly found drives were kept depended on a leftover value in memory. With bad luck: "Drive configuration is changed", and then no disks at all. And with other values it wrote the settings chip again at every start.
2. It never looked at the card's answer about the hot fix list. C always passed. D always got "not initialized", with a wait for a key at every start, and setting up D always erased its list.
3. A refused write crashed the PC.
4. A read that came back short counted as good. The new INT 13h reports an error.

**In the firmware, those that could damage data:**

1. IDENTIFY and the setup's commands stored their data over a cached sector.
2. With write through on, a write into a cache line that was still being filled from the disk could lose a sector.
3. A read could start a second write-back in the middle of another one.
4. A request over the end of drive C went on in drive D.
5. When a cache line couldn't be read completely, wrong data could stay in the cache as good, or be written to the disk.
6. A reset by the PC in the middle of a transfer could leave a cache line with another line's data.
7. The hot fix list: written to sector 0 in one case, not saved in another, and overwritten or overfull in others. On linked drives a spare sector could go to the wrong drive.

**The rest:** hangs with 256 sectors with the cache off, after some disk errors, and after a reset at the wrong moment; errors that the PC never heard of; and a lost command when it came right behind a query for a missing drive.

## Limits

- **Two linked drives stop at 128 GB for the pair.**
- **Drive C must be on the first cable,** as in the original. With drives on the second cable only, the PC gets no disks.
- **The setup shows at most 8063 MB for a drive** (16383 cylinders). The start-up screen shows the real size.
- **"Hot fix area start at cylinder" in the setup is wrong for LBA drives.** The area is the last 257 sectors.
- **Leaving the setup with "Exit without updating EEPROM" drops newly found drives too,** so there are no disks until the next start. As in the original.
- **With the cache off, a write to a new bad sector is an error for the PC.** Hot fix takes over bad sectors only with the cache on. As in the original.
- **Slow without this BIOS or a driver that knows the card.** The normal commands move 16 bits at a time, and the card's CPU has to rearrange each sector. We estimate about 100 KB/s. The BIOS uses the card's own 32-bit commands B2h and B3h.
- **No Windows driver of ours for this card yet.**

## What was tested

- **The original ROMs run in the emulator,** from the start-up screen to INT 13h, and never do anything there that our model of the chip doesn't know.
- **Firmware** (`emu\attest`): random reads and writes checked on disk, up to four 128 GB drives, linked pairs, all cache line sizes, one and two banks, cache off, write through, hot fix, bad sectors, resets by the PC, setup commands in between, and a fast PC.
- **BIOS and firmware together** (`emu\atpc`): a second CPU runs the start-up code and INT 13h. All mixes of old and new, linked drives, the setup by keystrokes, and creating the hot fix lists there.

What only a real card can show: whether the chip behaves as the original firmware suggests where we had to guess. The guesses are at the top of `emu\acard.c`.

## Rebuilding

- `perl src\build_at.pl` needs NASM, Perl and the original ROMs in `Origonal\data-technology-corporation-dtc2177a`.
- `emu\build.sh` builds the emulator, with the CPU from `Tekram\emu`.
- `emu\fwrun.sh ../ROM/VL-CACHE_FW_4.30_LBA.bin -N < test_fw.txt` runs the firmware list. For `test_hard.txt` (bad sectors and resets) add `-x` and a number to each line for another random run.
- `emu\pcrun.sh < test_pc.txt` runs the BIOS list.

For programs that talk to the card: unlock (A0h) returns F4 30 26 0C 23 for version 4.30, 2026-12-23. LBA is only there from 4.30 on.
