# PCACHE: Windows 95/98 driver for the Promise caching IDE cards

For the DC200, DC420, DC4030VL, DC4030VL-1, DC4030VL-2 and EIDE4030Plus, with drives up to 128 GB.

**Status, 2026-12-21: works in Windows 98 SE in the emulated PC, also with "16-bit Only" set in our BIOS. Not tried on a real
card or in Windows 95.** Back up first.

## What you need

- **Our patched firmware on the card** (`..\..\Build`), with the MD5s in its README. With Promise's own firmware the driver
  refuses the card, and Windows runs the disks through the BIOS instead.
- **The disks set up under our BIOS** (`..\..\BIOS`), if Windows starts from the card.

## Install

1. Copy `PCACHE.INF` and `PCACHE.MPD` to a folder on the disk or a floppy.
2. In Device Manager, open the hard disk controller the card shows up as, usually "Standard IDE/ESDI Hard Disk Controller".
3. Choose Driver, Update Driver, pick the driver from a list, Have Disk, and point it to the folder.
4. Pick "Promise caching IDE controller (128 GB driver)" and restart.

**Check it:** System Properties, Performance should say "File System: 32-bit".

**If Windows doesn't start:** boot to "Command prompt only" (F8) and delete `C:\WINDOWS\SYSTEM\IOSUBSYS\PCACHE.MPD`.
Windows then uses the BIOS, as it does when the driver refuses a card. (Tried by deleting it in MS-DOS mode: Windows started and
copied files correctly.)

## What it does

- Up to 4 drives (2 on the DC420), by interrupt, with 32-bit data where the card has it, unless our BIOS's setup says
  "Data Transfers: 16-bit Only". It reads that from the card's settings memory, so it applies with the BIOS on another
  card or none, but not on the DC420, which has no settings memory.
- Turns interrupts off for the three reads of `1F2h` that switch the card to 32-bit data, as Promise's driver does.
- Writes the card's cache out when Windows shuts down or goes to MS-DOS mode, and before it first talks to the card.
- After 15 seconds without an answer, it resets the card and reports an error. Unwritten data in the cache survives that.

## Tests

All in the emulated card and PC.

| Test | Result |
|---|---|
| The driver's own code against the card's firmware: 6 firmwares, disks of 400 MB, 20 GB and 128 GB, all cache modes, bad sectors, restarts during write-back | 18 of 18 pass |
| Promise's own firmware (1.2, 2.3, 4.50, 4.6, 1.3 for the DC420) | left alone, 5 of 5 |
| Windows 98 SE starts, copies 48 files and shuts down, on each of the 6 firmwares | identical files, clean disks |
| Windows copies 828 files (about 80 MB) to sectors above 15 GB (4.50) | identical |
| MS-DOS mode, copy 48 files there, straight back to Windows (4.50) | identical |
| The same with BIOS V0.3, on each of the 6 firmwares: 924 files copied in Windows and 258 in MS-DOS mode | identical, 6 of 6 |
| Performance tab | 32-bit, no compatibility mode |

The DC200's firmware ran in the emulated VLB card in Windows, because there is no emulated ISA card.

**Not tested:** a real card, Windows 95, 98 first edition or ME, a card at 170h, bad sectors or more than 2 drives in Windows,
suspend, and Windows NT (there is code for it, never run).

## Known limits

- **PIO only.** The cards have no usable DMA.
- **It doesn't check the PC's memory bus** as the BIOS does, so on a 386SX or 486SLC it uses 32-bit data if its test passes. Set
  "16-bit Only" there if that causes trouble.
- **It can hold the CPU for up to about 40 ms** in one go during a large cached read, which could upset sound or a fast serial port.
  Shorter turns cost up to half the speed on scattered reads.
- **Bad sectors:** with the cache on, an error takes about 17 seconds. With the cache off, under 1.5.

## Build

- `build.sh` needs Open Watcom. It makes `PCACHE.MPD` (MD5 `da80908b9b9635c267d87fd5bbc6919d`).
- `test\build.sh` needs MSYS2's gcc. `test\drvtest.exe FIRMWARE.BIN` runs the driver on the emulated card, without Windows.
- What we learned about Windows' side is in `..\DRIVER_NOTES.md`.
