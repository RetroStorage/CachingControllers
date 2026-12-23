# Firmware 4.6 LBA (EIDE4030Plus): test build

**Use only the chips with these MD5s.** Every build before 2026-12-21 can hang the card on a cached write
across a multiple of 8 GB. The build with E chip MD5 `bbc0b466...` doesn't, but a Windows driver can hang with it when it
reads above 8 GB. This one fixes both (items 4 and 9 in `..\..\FW46_CHANGES.md`). DOS and the new BIOS work with either.

**Since 2026-12-23** a card with bad cache memory blinks its LED instead of crashing at power-on (item 11 there). Nothing else changed, so the
build before it (E chip MD5 `f153a9ad...`) is fine on a card with good memory.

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
  On 2026-12-23 it also showed at 16 MHz (2 of 6 runs, an `F3h` write that never starts), in this build and the one before it alike.
  At 20 MHz 6 of 6 passed. This card's CPU is rated 20 MHz, but may really run at 16 (32 MHz oscillator, halved).

The memory-test build of 2026-12-23 passed 60 of 60 general runs.

The other test counts below are from earlier builds.
Byte 43h of the image is now `L`, which tells the new BIOS (`..\..\BIOS`) that the card is patched.

**Only use chips with the MD5s below. Don't use the earlier builds:**
- E chip MD5 0736889f...: with the cache off it read the wrong sectors above 256 MB.
- E chip MD5 7976d79c...: a write across a 128 MB boundary could hang the card, as in Promise's original.
- E chip MD5 5afd60e8...: the flush could write garbage to a wrong address (item 6 in `FW46_CHANGES.md`).

Untested on hardware. It passes in the emulated card (`86Box/test/pctest`): 81 of 81
general runs, and 36 of 36 writes across a 128 MB boundary.

**Known limit:** with a very fast PC (5 to 50 us between sectors) 23 of 24 runs pass. In the other one the card
stopped answering. The original 4.6 also fails 1 of 24, by returning wrong data.

Built from `Origonal/eide-4030-r4-6-bios/4030_R4.6_EVEN/ODD.bin`
by `perl ..\build_fw.pl ... FW46\fw46.asm "FW46\FW 4.6 LBA"`. The change list is in
`..\..\FW46_CHANGES.md`.

| File | MD5 |
|---|---|
| `FW 4.6 LBA E (27C128).BIN` (even, 16 KB) | 1df70e0668470e1e7afc295a9044efc2 |
| `FW 4.6 LBA O (27C128).BIN` (odd, 16 KB) | 6971327e5d26842c6105e882ce24e2ee |
| `FW 4.6 LBA (32K image).BIN` (interleaved, for reference) | 8154cc424c53172ab8cae28efc3cefeb |

- 868 bytes changed in 76 places. Every original byte that was replaced was
  checked against the original first.
- New code at 6500h, in space that was empty.
- Word checksum fixed (0000h), reset vector unchanged. Version still reads 4.6 / type 43h.
- If the card has 27C512 sockets, put each 16 KB image in the top quarter of the
  chip (offset C000h), the same as the swap-test images.

## What to test, in order

1. **Nothing broken (stock V4.44 or V3.3 BIOS, drive under 8 GB).** Boot, run the
   Promise setup, copy and compare a large set of files in each cache mode,
   including cache off. Everything should behave exactly as with the original 4.6:
   below 8.4 GB the card still sends CHS commands of its own, built the same way.
2. **Cache off + LBA operating system.** With an OS that talks to the drive in LBA
   itself (Linux, NT, Windows 9x 32-bit disk access), write and compare files that
   sit above 256 MB on the disk. This was broken in the original 4.6 and 4.50
   (reads and writes went to the wrong place).
3. **Drive bigger than 8.4 GB, same kind of OS, cache on.** Write a known pattern
   across the whole disk, then read it back and compare. Pay most attention just
   below and above 8 GB (2^24 sectors), 8.4 GB (cylinder 16383), 16 GB and 32 GB,
   and the end of the disk. Linux: `dd` a pattern and `cmp`, or `badblocks -w`.
   Test drives 0 and 1 (the standard commands only reach the first channel).
4. Repeat 3 with the cache in write-back mode, and reboot between writing and
   reading. That checks that delayed writes reach the right sectors.

With the stock BIOS, DOS still stops at 8.4 GB. Going past that from DOS needs the
new BIOS, in `..\..\BIOS`.
