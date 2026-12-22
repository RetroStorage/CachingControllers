# DC4030VL firmware 1.2 LBA: test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `ce8b760f...` doesn't, but a Windows driver can hang with it when it
reads above 8 GB. This one fixes both (items 4 and 9 in `..\..\FW46_CHANGES.md`). DOS and the new BIOS work with either.

Since 2026-12-22 the cache also keeps data that is read again (item 10 there). The last build of 2026-12-21 lacks that, but is
otherwise the same.

All six patched firmwares were tested in the emulated card after that change:

- 60 of 60 general runs, up to 128 GB, and 36 of 36 runs with a fast PC.
- 12 of 12 runs of our Windows driver's code.
- **Known limit:** with a slow card CPU (12 MHz) and a PC faster than any real one, 3 of 32 runs hang or return wrong data. It was
  4 of 32 without the change, so the fault is older. The cause isn't known.

The other test counts below are from earlier builds.
Byte 43h of the image is now `L`, which tells the new BIOS (`..\..\BIOS`) that the card is patched.

LBA28, up to 128 GB. **It passes in the emulated card, and hasn't been tried on a real card.**

| File | Use | MD5 |
|---|---|---|
| `DC4030VL FW 1.2 LBA E (27C128).BIN` | even chip | 8c2c6fd0ddbae86165d14068c2797855 |
| `DC4030VL FW 1.2 LBA O (27C128).BIN` | odd chip | 7ab98e8d9bae656dce11803851f97550 |

The card still reports version 1.2, so label the chips.

## It's built on 2.3's code, not 1.2's

- **Why:** the original 1.2 fails in the emulated card. It hangs, or returns old data, when commands
  come quickly. The original 2.3 rarely does, because Promise fixed most of its interrupt handling. This
  build fixes the rest.
- **What stays from 1.2:** everything specific to this board. That's the version bytes, how it picks the
  BIOS address, and no jumper reads on port `50h`. The code under `BOARD_VL` in
  `..\DC4030VL-1\dc4030vl1_23.asm` is the whole list.
- **The risk:** 2.3 also reads the cache chip's interrupt state through port `02h`, which 1.2 uses less.
  The DC200's firmware does the same on another PAL-logic board with the same cache chip, so it should
  work. Only a real card can show it.

Build it with the **DC4030VL-1's** EPROMs as input:
`perl build_fw.pl ..\Origonal\dc4030vl-1-43205\p43205-e.BIN ..\Origonal\dc4030vl-1-43205\p43205-o.BIN DC4030VL\dc4030vl.asm "DC4030VL\DC4030VL FW 1.2 LBA"`

The changes and the emulator tests are listed in `..\DC4030VL-1\README.md`.

## What to test on the card, in order

Use a drive you can erase, and keep the original chips.

1. **Drive under 8 GB, stock BIOS.** Boot, run the setup (F2), then copy and compare a large
   set of files in Turbo, Fast and cache off.
2. **LBA operating system** (Linux, NT, or Windows 9x with 32-bit disk access). The original
   firmware can't take LBA commands at all, so this is the first new thing to see working.
   Write and compare files above 256 MB on the disk, with the cache on and off.
3. **Drive over 8.4 GB, same kind of OS, cache on.** Write a pattern over the whole disk, then
   read it back and compare.
4. **Step 3 again in Turbo.** Shut down cleanly, reboot between writing and reading, then compare.

The stock BIOS is still CHS only, so DOS keeps its 504 MB limit until the new BIOS is done.
A new BIOS must not send `F2h`/`F3h` with more than 255 sectors: a count of 0 crashes the
card's CPU, in Promise's originals too.
