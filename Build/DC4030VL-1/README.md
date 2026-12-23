# DC4030VL-1 firmware 2.3 LBA: test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `1a284cfd...` doesn't, but a Windows driver can hang with it when it
reads above 8 GB. This one fixes both (items 4 and 9 in `..\..\FW46_CHANGES.md`). DOS and the new BIOS work with either.

**Since 2026-12-23** the card reads ahead when the PC reads in order (item 12 there), and a drive that refuses a command no longer stops it
(item 13). The builds before that are otherwise the same.

This build in the emulated card, for each of the six firmwares:

- 48 of 48 general runs, up to 20 GB, and 12 of 12 runs that read in order with writes in between, up to 128 GB with a fast PC.
- Reading in order past bad sectors, and with resets by the PC in the middle: pass.
- Our Windows driver's code, in all three cache modes: pass.
- `I13TEST` in the emulated PC, through our BIOS: pass.
- Not tried again: Windows itself.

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
| `DC4030VL-1 FW 2.3 LBA E (27C128).BIN` | even chip | 8899e8d43bf61b6f38c48de1800fba12 |
| `DC4030VL-1 FW 2.3 LBA O (27C128).BIN` | odd chip | ee8f051801cc36ed5dda19225347c8b2 |

The card still reports version 2.3, so label the chips.

Build: `perl build_fw.pl ..\Origonal\dc4030vl-1-43205\p43205-e.BIN ..\Origonal\dc4030vl-1-43205\p43205-o.BIN DC4030VL-1\dc4030vl1_23.asm "DC4030VL-1\DC4030VL-1 FW 2.3 LBA"`

## What changed

- **LBA commands are new.** 2.3 kept only the head number from the drive/head register. Read, write,
  verify and format now take LBA or CHS.
- The cache keeps the full 28-bit address, so data 8 GB apart doesn't collide.
- The card's own reads and delayed writes use LBA above 8.4 GB.
- The Promise `F2h`/`F3h` commands accept 28-bit addresses.
- With the cache off, the cylinder is no longer cut to 11 bits.
- **A write that crosses a 128 MB boundary no longer hangs the card.** This is Promise's bug, in every
  original tested. See item 4 in `..\..\FW46_CHANGES.md`.
- **A read miss blocks interrupts before it edits the cache lists.** The originals skip that when the
  drive is busy, which can damage the lists. See item 5 in `..\..\FW46_CHANGES.md`.
- **The flush sweep stays inside its table.** The originals can run one slot past the end and write
  garbage to a wrong address. See item 6.
- **A fast PC no longer gets the previous command's data.** See item 7.

## Tests in the emulated card

Both this build and the DC4030VL's pass all of these:

- 81 of 81 general runs. Disks from 400 MB to 128 GB, 1 to 4 drives, 512 KB to 16 MB of cache, all three cache modes, and CHS, LBA
and `F2h`/`F3h` commands, with extra traffic at the 128 MB, 256 MB, 8 GB and 8.4 GB points and the end of the disk.
- 24 of 24 runs with a very fast PC (5 to 50 us between sectors). The original 2.3 passes 20 of 24.
- Writes across a 128 MB boundary pass 36 of 36, and the verify command 8 of 8.

**Not covered:** real timing, the card's own logic, format commands, and the BIOS.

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
