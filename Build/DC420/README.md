# DC420 firmware 1.3 LBA: test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `e4f55d25...` doesn't, but a Windows driver can hang with it when it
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
Built by `perl build_fw.pl "..\Origonal\dc420roms\DC420 Firmware E.BIN" "..\Origonal\dc420roms\DC420 Firmware O.BIN" DC420\dc420_13.asm "DC420\DC420 FW 1.3 LBA"`.

| File | Use | MD5 |
|---|---|---|
| `DC420 FW 1.3 LBA E (27C256).BIN` | even chip, 32 KB like the original | ac5782594da92db938f0b271cb30c0d7 |
| `DC420 FW 1.3 LBA O (27C256).BIN` | odd chip, 32 KB like the original | 6bfffb02bc7f3de5905bd78618045654 |
| `DC420 FW 1.3 LBA E (27C128).BIN` | the same code, 16 KB | bd140931ecf858a81dfd21eaef79d368 |
| `DC420 FW 1.3 LBA O (27C128).BIN` | the same code, 16 KB | 5d7ca94ebd6704a27f2573ee5050fb5c |

Burn the 27C256 pair and keep the original chips. **The version still reads 1.3**, so label the new ones.

## What changed

The original 1.3 already takes LBA commands, but its cache only handles the first 8 GB. This is the same
patch as firmware 4.6 LBA (see `..\..\FW46_CHANGES.md`), moved to the DC420's addresses:

- The cache keeps the full 28-bit address, so data 8 GB apart no longer collides.
- The card's own reads and delayed writes use LBA above 8.4 GB.
- The Promise `F2h`/`F3h` commands accept 28-bit addresses.
- With the cache off, LBA works above 256 MB and CHS above cylinder 2047.
- The four Promise bugs are fixed (items 4 to 7): the 128 MB write hang, the cache lists, the flush
  running past its table, and the previous command's data on a fast PC.

858 bytes changed in 77 places. Every replaced byte was checked against the original first.

## Tests in the emulated card

The emulator runs this firmware unmodified, but it models the DC4030VL family, not the DC420's own board.

- 81 of 81 general runs: disks from 400 MB to 128 GB, 1 and 2 drives, 512 KB to 16 MB of cache, all three
  cache modes, and CHS, LBA and `F2h`/`F3h` commands.
- 24 of 24 runs with a very fast PC (5 to 50 us between sectors).
- 36 of 36 writes across a 128 MB boundary. The original 1.3 passes 12 of 36.
- 8 of 8 verify commands.

**Not covered:** real timing, the card's own logic, format commands, and the read-ahead cancel code.

## What to test on the card, in order

The DC420 has no BIOS, so the motherboard BIOS or the operating system has to do the LBA. Use a drive you can erase.

1. **Drive under 8 GB.** Boot, then copy and compare a large set of files with the cache on.
2. **LBA operating system** (Linux, NT, or Windows 9x with 32-bit disk access). Write and compare files above
   256 MB on the disk. If you can turn the cache off, do it again that way.
3. **Drive over 8.4 GB, same kind of OS, cache on.** Write a pattern over the whole disk, then read it back
   and compare.
4. **Step 3 again,** but shut down cleanly and reboot between writing and reading.
