# DC4030VL-2 firmware 4.50 LBA: test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `37b70e4a...` doesn't, but a Windows driver can hang with it when it
reads above 8 GB. This one fixes both (items 4 and 9 in `..\..\FW46_CHANGES.md`). DOS and the new BIOS work with either.

**Since 2026-12-23** the card reads ahead when the PC reads in order (item 12 there), and a drive that refuses a command no longer stops it
(item 13). The builds before that are otherwise the same.

This build in the emulated card, for each of the six firmwares:

- 48 of 48 general runs, up to 20 GB, and 12 of 12 runs that read in order with writes in between, up to 128 GB with a fast PC.
- Reading in order past bad sectors, and with resets by the PC in the middle: pass.
- Our Windows driver's code, in all three cache modes: pass.
- `I13TEST` in the emulated PC, through our BIOS: pass.
- Not tried again: Windows itself.

With a PC faster than any real one, some runs of 4.50 and 4.6 stop in an `F2h` or `F3h` command: 20 of 26 passed on 4.50 (22 of 26
before the change) and 33 of 40 on 4.6 (34 of 40 before). The fault is older, and its cause isn't known.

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
Built by `perl build_fw.pl "..\Origonal\promise-dc4030vl-2-lba-bios\Promise DC4030VL-2 E R4.50.BIN" "..\Origonal\promise-dc4030vl-2-lba-bios\Promise DC4030VL-2 O R4.50.BIN" DC4030VL-2\dc4030vl2_450.asm "DC4030VL-2\DC4030VL-2 FW 4.50 LBA"`.

| File | Use | MD5 |
|---|---|---|
| `DC4030VL-2 FW 4.50 LBA E (27C512).BIN` | even chip, 64 KB like the original | 39b9325e74f863323a423329bca1462d |
| `DC4030VL-2 FW 4.50 LBA O (27C512).BIN` | odd chip, 64 KB like the original | 562e3a99e799458d0e143f5db5b31da1 |
| `DC4030VL-2 FW 4.50 LBA E (27C128).BIN` | the same code, 16 KB | b581fc08cb33f28f8233345afb75da0a |
| `DC4030VL-2 FW 4.50 LBA O (27C128).BIN` | the same code, 16 KB | 360dbe935a19fd8695e5bd183f5e139e |

The original chips are 27C512, with the code in the top 16 KB and the rest blank. Burn the 27C512
pair, or the 27C128 pair if the card's sockets and jumpers take 27C128s. Keep the original chips.
**The version still reads 4.5**, so label the new ones.

## What changed

4.50 and 4.6 are the same code at the same addresses, apart from the version number and the start-up
code above `7C00h`. So this is the EIDE4030Plus patch without item 11, a repair 4.50 doesn't need (`..\FW46\fw46.asm`, explained in
`..\..\FW46_CHANGES.md`), put on 4.50 with its own start-up code left alone. All 59 checks on the
original bytes passed.

- The cache keeps the full 28-bit address, so data 8 GB apart no longer collides.
- The card's own reads and delayed writes use LBA above 8.4 GB.
- The Promise `F2h`/`F3h` commands accept 28-bit addresses.
- With the cache off, LBA works above 256 MB and CHS above cylinder 2047.
- The four Promise bugs are fixed (items 4 to 7 in `FW46_CHANGES.md`).

## Tests in the emulated card

- 81 of 81 general runs: disks from 400 MB to 128 GB, 1 to 4 drives, 512 KB to 16 MB of cache, all
  three cache modes, and CHS, LBA and `F2h`/`F3h` commands.
- 24 of 24 runs with a very fast PC (5 to 50 us between sectors). The original gets 23 of 24.
- 36 of 36 writes across a 128 MB boundary.
- 8 of 8 verify commands.

**Not covered:** real timing, the card's own logic, format commands, and the read-ahead cancel code.

## What to test on the card

The same steps as for the EIDE4030Plus, in `..\FW46\README.md`. V4.44, the card's own BIOS, has no
LBA for programs, so drives over 8 GB need the new BIOS or an operating system that does its own LBA.
