# Promise DC-4030VL: adding ECHS and LBA

Findings from 2026-12-20. These are read from disassembly only, before anything was patched. What was built since is in `FW46_CHANGES.md` and `Build`.

## The ROM sets

| Set | Firmware (E + O) | Host BIOS (X) | LBA |
|---|---|---|---|
| `promise-4030vl-bios-v1-2` | P43102, 32 KB | V1.2 (P43102), 12 KB, 1992 | No |
| `dc4030vl-1-43205` | P43205, 32 KB | V2.2 (P43204), 14 KB, 1993 | No |
| `promise-dc4030vl-2-lba-bios` | R4.50: 32 KB of code at the top of a 128 KB pair, the rest FFh | V4.44 "bugfixed", 14 KB, 1994 | Yes |
| `eide-4030-r4-6-bios` | R4.6: as R4.50 with 932 bytes changed | (none) | Yes, presumably |
| `dc440roms` | | DC-440 SCSI card (AHA-154x compatible) | Not part of this work |

Firmware: interleave E (even bytes) and O (odd bytes). It runs on the card's own x86 CPU, with the reset vector at the top: `JMP F800:7C2C`. Offsets below are within the 32 KB image (= F800:offset). For R4.50, add 18000h to get offsets in the 128 KB file.

**Checksums:** both firmwares have a 16-bit word sum of 0000h over 32 KB. The X ROMs have a byte sum of 00h. Every patch has to fix the sum.

## Summary by card

| Card | ROM set | Firmware | Firmware addressing (to the drive) | Host BIOS | BIOS addressing (INT 13h) |
|---|---|---|---|---|---|
| DC-4030VL | `promise-4030vl-bios-v1-2` | 1.2 (`40 01 02`) | CHS, full 16-bit cylinder; no LBA | V1.2 | CHS, no translation, capped at 1024 cyl (504 MB) |
| DC-4030VL | `dc4030vl-1-43205` | 2.3 (`41 02 03`) | CHS, full 16-bit cylinder; no LBA | V2.2 | CHS, no translation, capped at 1024 cyl (504 MB) |
| DC4030VL-2 | `promise-dc4030vl-2-lba-bios` | 4.50 (`43 04 05`) | LBA (28-bit) and CHS | V4.44 | Translated CHS (`A0h` FDPT), sent as LBA or the drive's real CHS; no INT 13h extensions (8 GB) |
| DC4030VL-2 | `eide-4030-r4-6-bios` | 4.6 (`43 04 06`) | LBA (28-bit) and CHS | (none) | |
| DC420 | `dc420roms` | 1.3 (`45 01 03`) | LBA (28-bit) and CHS | (none; motherboard BIOS) | Whatever the motherboard BIOS does; IDENTIFY passes through |
| DC-440 (SCSI) | `dc440roms` | 1.70 | SCSI (block addressing); not ATA | 1.80 | SCSI; "INT 13h translation for DOS drives > 1 GB" (64 heads, 32 sectors) |

## DC420 (added 2026-12-20)

`Origonal\dc420roms` holds **one firmware, not a firmware and a BIOS.** The two files are the two halves of one firmware:
- `DC420 Firmware E.BIN` (originally `420 Firmware.BIN`) holds the even bytes.
- `DC420 Firmware O.BIN` (originally `420 bios.BIN`) holds the odd bytes.

Interleaved, the code is the top 32 KB (each 32 KB file's lower 16 KB is zeros). The word sum is 0000h and the reset vector is `JMP F800:7C2C`. There's no host BIOS image in the folder.

- **It already has LBA:** the same `test bl,40h` branch as R4.50, at six places (`10CFh`, `150Ch`, `1743h`, `5A14h`, `5D8Ch`, `6022h`). Drive/head is built the same way, so LBA requests reach the drive with bit 6 set (`4161h`).
- **It's different hardware:**
  - The reset code is new: it toggles port `00h`, writes `1Ah`, `04h`, `08h` and `16h`, and has its own memory test.
  - It never touches `50h`, so there's no bit-banged EEPROM (V1 and VL-2 both have one).
  - It has none of the VL-2's `52h`–`58h` registers.

  So its chip is neither V1's nor the VL-2's, and its firmware can't be swapped onto the others.
- It has two of the 2047-cylinder masks (`14EBh`, `5D09h`).
- With no BIOS chip, LBA depends on the **motherboard BIOS**. That needs:
  - the firmware's IDENTIFY answer to set word 49 bit 9 (LBA supported), not checked yet
  - the motherboard BIOS to support LBA or ECHS

**IDENTIFY is passed straight through.** ECh goes to `5F83h` (command state `2Eh`), which sends the command to the drive (`call 4139h`) and returns the drive's own 512 bytes. No firmware touches IDENTIFY word 49 (byte offset 62h): not the DC420's, not V1's, not R4.50's. So the motherboard BIOS sees the drive's real LBA bit and the drive's real geometry. Any LBA drive shows as LBA-capable, and the firmware handles LBA commands.

**Possible catch with the cache off:** the routine at `14E3h` cuts the cylinder register to 11 bits (`and [si+4],7FFh`) without checking LBA. In an LBA command, those registers hold address bits 8–23, so with the cache off, reads above 2^19 sectors (256 MB) might go to the wrong place. It isn't proven that LBA commands reach that routine. Test LBA with the cache on first, then off, using a file stored above 256 MB.

## Version numbers

The firmware's version is in bytes `41h`/`42h` (major, minor). Byte `40h` looks like a board type. All four bytes `40h`–`44h` are copied into the setup data the host reads. V4.44 prints the version from `5BAh` with "Primary Controller: Firmware V" and **doesn't otherwise test it**: no compare on the version or type was found. So changing the version number won't turn features on or off in V4.44.

The plan for patched builds is to match the LBA ROMs:
- firmware `41h`/`42h` = `04 05` (4.50)
- host BIOS text "V4.44"
- keep each board's own type byte (`40h`/`41h`/`45h`) so the boards stay distinguishable
- fix the checksums afterwards

The DC420 firmware is a third model for the V1 port, next to R4.50: the LBA branch is the same code in both.

## The card's I/O map (as the firmware sees it)

- The host's IDE commands land in a buffer at `[0xE2]`: `+1` drive number (set from the DRV bit; bit 2 is the LBA flag in R4.50), `+2` sector count, `+3` sector, `+4/+5` cylinder (word), `+6` drive/head, `+7` command.
- The drive's IDE registers are at even ports `40h`–`4Eh` (data, error/feature, count, sector, cylinder low, cylinder high, drive/head, status/command).
- Dispatch on the high nibble of the command (V1 `5179h`, table `4F96h`): 2x read `5934h`, 3x write `5C15h`, 4x verify `5CCCh`, 5x format `5D60h`, 7x seek `5D55h`, 9x `5D8Dh`, Ex `5E36h`, Fx goes to the table at `4FB6h` (Promise's commands F2h/F3h…).
- Cache mode byte: `[0x1556]` in V1, `[0x1554]` in R4.50. Value 3 sends reads and writes down the uncached path.

## The drive side already passes LBA and big cylinders

Sending a command to the drive (V1 `41DDh`, R4.50 `1C139h`, the same code):

```
mov al,[si+1]      ; drive number + flags
shl al,4
or  al,0xA0
or  [si+6],al      ; drive/head = A0h | drive<<4 | head
...
mov dx,0x42 / mov cx,6 / outsb   ; copy +1..+6 to ports 42h..4Ch
```

- The cylinder goes to the drive as two whole bytes, so physical cylinders above 1023 reach the drive unchanged.
- R4.50 sets **bit 2 of `[si+1]`** for an LBA request. The `shl al,4` turns that into bit 6 (LBA) of drive/head. V1 has the same code, so setting that bit in V1 gives the drive an LBA command with no change here.

## What R4.50 adds (the model for V1)

1. **The read, write and other command entries keep drive/head whole.** V1 masks it straight away (`and byte [si+6],0Fh` at `5940h`, `5C22h`, `5D6Dh`, …), which loses the LBA bit. R4.50 (`1DA0Eh`) leaves it in place.
2. **An LBA branch before the step that turns CHS into a cache block number** (R4.50 `192A7h`):
   ```
   mov si,[0xE2]
   mov bl,[si+6]
   and byte [si+6],0Fh
   test bl,40h
   jz  chs                 ; old code: cyl*H*S + head*S + sector-1
   mov cl,[si+3] / mov ch,[si+4] / mov dl,[si+5] / mov dh,[si+1]
   or  byte [si+1],4       ; LBA flag, becomes drive/head bit 6 later
   jmp join
   ```
   V1 has the same CHS step in more than one place: `1166h`, `599Ah`, and the others with `mul` against the tables `[bx+149Eh]` (sectors) and `[bx-5A4Ah]` (heads × sectors). Each one needs the branch. R4.50 has it at `192B2h`, `19771h`, `199A8h`, `1DA77h`, `1DDEFh`, `1E09Ah` (the `test bl,40h` sites).

## The 2047-cylinder mask

`and word [si+4],07FFh` is at V1 `1469h`, in the routine at `1461h`. That's state `16h`, which the read entry (`594Bh`) picks only when cache mode = 3. So the mask only affects uncached reads; cached reads and writes don't pass through it. R4.50 still has one (`1DD6Ch`, before state `18h`), so it's probably for a command that is never more than 2047 cylinders (format?). It needs checking before LBA is used with the cache off.

## Free space in the V1 firmware

Runs of zeros at `1C14h`–`1FFFh` (1004 bytes), `2F31h`–`3FFFh` (4303 bytes), and `622Ah`–`7BFFh` (6614 bytes). That's plenty for the branches. Check that none of it is used as data before using it.

## Host BIOS (X ROM)

- V2.2: hooks INT 13h at `3082h`, handles 02h/03h/0Ch itself, and sends everything else on to the old handler. Function 08h stops at 1024 cylinders (`cmp cx,400h` at `0377h`). There's no translation.
- V4.44: the drive table (FDPT) is in translated format (`A0h` signature in byte 3). For each request it turns the CHS into a sector number (`2DBh`) and then either:
  - sends it as LBA (drive/head `E0h | drive`), or
  - converts it to the drive's real CHS (`290h`).

  It writes to the drive through `1F7h`, using Promise's commands `F2h` (read), `F3h` (write) and `F4h`.
- V2.2 is 14 KB in a 16 KB chip, so there are about 2 KB to spare.

## Plan

1. **Firmware:** port R4.50's LBA branch into V1 P43205:
   - stop the early drive/head masks
   - add the branch at each CHS step
   - fix the word checksum
2. **Host BIOS:** port V4.44's translated FDPT, sector-number conversion and function 08h into V2.2, and fix the byte checksum.
3. **ECHS without the firmware patch:** the host BIOS sends the drive's real CHS (cylinders over 1023). The drive side already passes those through, but the cache's block-number step has to cope with them. It uses `mul`s that are 32 bits wide, so it should.
4. **Test** in 86Box, if it emulates this card. If not, test on real hardware with the patched EPROMs.

**The boards differ (found later):** at reset, R4.50 writes to card registers `52h`/`54h`/`56h`/`58h`, which V1 never uses. V1 writes a word to `50h`, which puts 07h in `51h`. So the VL-2 gate array is a newer chip, and the shortcut below probably fails. See `Swap test\README.md`.

**Shortcut to try first:** if the V1 and VL-2 boards use the same CPU, memory map and gate array, burn the R4.50 firmware (top 32 KB) and the V4.44 X ROM onto a V1 card. The code and port use match closely.
