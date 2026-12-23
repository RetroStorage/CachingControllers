# DC200 firmware 1.80 LBA: test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `d3ba2e87...` doesn't, but a Windows driver can hang with it when it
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
Built from `Origonal/Promise DC200/dc200/v1.80` by
`perl ..\build_fw.pl ... DC200\dc200_180.asm "DC200\DC200 FW 1.80 LBA"`.

| File | Use | MD5 |
|---|---|---|
| `DC200 FW 1.80 LBA E (27C256).BIN` | even chip, 32 KB like the original | 8906bfe755e409ecdf4d9584e055318b |
| `DC200 FW 1.80 LBA O (27C256).BIN` | odd chip, 32 KB like the original | a5b2fc93c59fbf2f8bd5bc34a8e678b2 |
| `DC200 FW 1.80 LBA E (27C128).BIN` | the same code, 16 KB | 105415c611161cd03c86bd4cceafe1c7 |
| `DC200 FW 1.80 LBA O (27C128).BIN` | the same code, 16 KB | 530debf0d3ab68afe0f3a96c5bb49290 |

**Only use chips with these MD5s.** Two earlier builds have faults: in the first (27C256 E chip
b0613fc2...) a write across a 128 MB boundary could hang the card, and in the second (47634b55...)
the flush could write garbage to a wrong address.

Burn the 27C256 pair. Keep the original chips and the stock BIOS V1.52.
**The version still reads 1.80**, so label the chips.

## What changed

The same patch as firmware 4.6 LBA (see `..\..\FW46_CHANGES.md`), moved to the 1.80 addresses:

- The cache keeps the full 28-bit address, so data 8 GB apart no longer collides.
- The card's own reads and delayed writes use LBA above 8.4 GB.
- The Promise `F2h`/`F3h` commands accept 28-bit addresses.
- With the cache off, the cylinder is no longer cut to 11 bits.
- A write that crosses a 128 MB boundary no longer hangs the card.
- **A read miss blocks interrupts before it edits the cache lists.** The originals skip that when the
  drive is busy, which can damage the lists. See item 5 in `..\..\FW46_CHANGES.md`.
- **The flush sweep stays inside its table.** The originals can run one slot past the end and write
  garbage to a wrong address. See item 6.
- **A fast PC no longer gets the previous command's data.** See item 7.
- **DC200 only:** the code that cancels a read-ahead (20C8h, 2105h) took the LBA flag for
  "second cable". It now looks only at the drive bits.

## Tests in the emulated card

81 of 81 general runs pass. Disks from 400 MB to 128 GB, 1 to 4 drives, 512 KB to 16 MB of cache, all three cache modes, and CHS, LBA
and `F2h`/`F3h` commands, with extra traffic at the 128 MB, 256 MB, 8 GB and 8.4 GB points and the end of the disk.

With a very fast PC (5 to 50 us between sectors) 24 of 24 pass. The original 1.80 passes 20 of 24.
Writes across a 128 MB boundary pass 36 of 36, and the verify command 8 of 8.

The original 1.80 fails the same tests: wrong data and then a crash of the card's CPU above
8 GB, and wrong data with the cache off.

**Not covered:**
- Real timing, and the card's PAL logic.
- The read-ahead cancel fix. The emulated drive never triggers that code, so it's checked by reading only.
- The BIOS. V1.52 still stops at about 8 GB.

## What to test on the card, in order

Use a drive you can erase.

1. **Drive under 8 GB, stock BIOS.** Boot, run the setup (F2), then copy and compare a large
   set of files in Turbo, Fast and cache off.
2. **Cache off, LBA operating system** (Linux, NT or Windows 9x with 32-bit disk access).
   Write and compare files above 256 MB on the disk.
3. **Drive over 8.4 GB, LBA operating system, cache on.** Write a pattern over the whole
   disk, then read it back and compare.
4. **Step 3 again in Turbo.** Flush or shut down cleanly, reboot between writing and reading,
   then compare.
