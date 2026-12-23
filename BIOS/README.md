# Promise cache card BIOS V0.5: test build

One 16 KB host BIOS for the DC200, DC4030VL, DC4030VL-1, DC4030VL-2, EIDE4030Plus and DC420. It finds
out which card it is on and shows only the settings that card has, in the screen layout of Promise's
V4.44. It's new code, not a patched V4.44. **It works in the emulated PC, and hasn't been tried on a real one.**

| File | Use | MD5 |
|---|---|---|
| `PCBIOS (27C128).BIN` | 16 KB, for the cards with a 27C128 BIOS chip | ab6917efbba01b3284c323d900f9c487 |
| `PCBIOS (27C256).BIN` | 32 KB, for the DC200 | dc7ce984c64f7039da8da16ad51944c5 |
| `CACHESET.COM` | the same setup from DOS, mainly for the DC420 | b227ce984365e8f4fa1c7b4155d8915e |

`perl build_bios.pl` builds all three. Keep the original chips.

**Don't use the older versions:**

- **V0.1 and V0.2 could lose data** if `CACHESET` ran while the card was still writing its cache to the disk, or after a
  very quick warm restart. V0.3 has the card finish writing first, so `CACHESET` can take a while after a lot of writing.
- **V0.1 mixes up the ROM addresses** of a DC4030VL when it saves settings.
- **V0.3 and older could pick 16-bit transfers for no reason** when they had to correct the card's saved settings (a
  new ROM address, or a checksum error). That only cost speed. In the emulator it happened on the DC4030VL-1.
- **`CACHESET` with MD5 `277ef7c0...` or older** can stop Windows' disk access and lose data if you run it in a DOS box
  inside Windows. The one above refuses to run there. In MS-DOS mode it works as before. The two chip files didn't change.

## What it needs and does

- **A 386 or later.** On a 286 it prints a message and leaves the drives to the PC's BIOS.
- **Drives up to 128 GB** with the patched firmware in `..\Build`. Function 08h gives DOS up to 8 GB, and
  the LBA functions (41h-48h) give the rest. With an original firmware it stops at 8 GB, because the
  original cache mixes up data above that.
- **Up to four drives.** V4.44 never looks for the third and fourth.
- **Data Transfers** (VLB cards only; the DC200 is always 16-bit):
  - **Auto** uses 32-bit if the card's settings block reads the same both ways, and the PC's memory bus is 32-bit.
    The bus check is Promise's own, from V2.2: it times word writes against dword writes. A 386SX or 486SLC gets 16-bit.
  - **16-bit Only** never switches the card to 32-bit. Our Windows driver follows this setting too.
  - The start-up screen says which one is used, for example "Data Transfers: 32-bit".
  - It's saved in a word only this BIOS uses (V4.44 ignores it). On the DC420 it lasts until the next reset.
- **Transfer rates** (new in V0.5, F3 in the setup): measures each drive for 6 seconds. It only reads.

  | Line | What it reads | What it shows |
  |---|---|---|
  | Card Cache to PC | the same 32 sectors, cache on | the card's PC side |
  | Same Sectors, Cache Off | the same 32 sectors, cache off | mostly the cable's speed, if the drive has its own buffer |
  | Disk in Order, Cache Off | 64 sectors at a time from the start of the disk | the drive itself |

  - With the cache off the card may read a sector and then pass it on, so the second and third lines include the PC side's time too.
  - It also shows the fastest PIO mode the drive lists. The card doesn't use that information.
  - The cache mode goes back to what it was afterwards.
  - From DOS, `CACHESET` measures with 16-bit transfers, so its figures can be lower than those from the start-up screen.
  - None of the makers' ROMs measures this. Their "transfer rate" and "PIO timing" lines come from the drive's own data.
- **Settings are stored the way V4.44 stores them.** V4.44 reads settings saved by this BIOS.
- **LBA Mode, per drive:** Auto, or Off for a drive that must stay at 528 MB or less.
- **Disk I/O Handler:** Fast runs from the ROM. Turbo copies the 1.5 KB of INT 13h code to RAM and takes 2 KB
  of base memory. Normal leaves the drives
  to the PC's own BIOS, as in V4.44.
- **A new BIOS address or IRQ** needs the PC's reset button or a power-off, and the setup says so.

## The DC420

It has the same setup command as the others, so the same screens work. But it has no ROM socket,
and no settings memory that we know of, so:

- `CACHESET` shows the screens from DOS.
- `CACHESET 1`, `2` or `3` in AUTOEXEC.BAT sets write-back, write-through or off at every start.
- The INT 13h part needs a ROM socket somewhere else in the PC, such as a network card's. In the emulated
  PC it runs the DC420 with drives of 20 and 127 GB.

## Moving a drive

**Back up first.** The drive geometry can differ from the one your old BIOS used. If it does, DOS may not
start or may misread the disk. Don't write to it: switch back, or partition the drive again.

## Tests in the emulated PC (386, DOS 6.22 and DOS 7.1)

| Test | Result |
|---|---|
| `I13TEST`: random reads and writes through INT 13h, 14 set-ups (V0.1) over all the firmwares, three cache modes, 1 to 3 drives up to 127 GB | 14 of 14 |
| DOS 7.1 on FAT32, 12 runs (V0.1) at 8 to 127 GB, with patched firmware for all the card types; files compared outside the emulator | 12 of 12 |
| DOS 6.22 file copies, 8 runs (an earlier build) | 8 of 8 |
| Setup: save, restart, settings still there, on six firmwares; V4.44 reads them too | pass |
| `CACHESET` from DOS on the DC420 and DC4030VL-2 | pass |
| V0.2: all six ROM addresses on the DC4030VL, shown and saved with the codes Promise's 1.2 uses | pass |
| V0.2: `I13TEST` on all six firmwares, 7 set-ups at up to 127 GB; `CACHESET` on three of them | pass |
| V0.3: what `CACHESET 1` does, 250 times a run in the middle of random writes, on all six patched firmwares (V0.2 hung the card and lost data in 4 of 24) | 18 of 18 |
| V0.3: the same on a slow drive with 8 MB of cache, where the card writes for up to 28 seconds first, on 1.2 and 4.50 | 2 of 2 |
| V0.3: `I13TEST` and `CACHESET` on all six patched firmwares with 2 or 3 drives up to 127 GB | pass |
| V0.3: Promise's original firmwares. 2.3 hangs on a write across 128 MB, a fault of its own | 5 of 6 |
| V0.3: `CACHESET` with a plain IDE drive or no drive: "No Promise cache card found", and the drive still works | pass |
| V0.3 with Windows 98 SE on all six patched firmwares, with our driver: start, 876 files copied in Windows and 258 in MS-DOS mode to sectors above 15 GB, `CACHESET` in MS-DOS mode, back to Windows, copy, shut down | 6 of 6, files identical |
| The same without our driver, so Windows does all its disk access through this BIOS | 6 of 6, files identical |
| `CACHESET 1` over and over in a Windows DOS box during a big copy, 4.50, with and without our driver. The older `CACHESET` stopped the copy both times | no wrong files: 828 of 828 with the driver, 817 of 828 without when the test ended |
| V0.4: `I13TEST` and `CACHESET` on all six patched firmwares, Auto: the DC200 uses 16-bit, the five VLB cards 32-bit | 6 of 6 |
| V0.4: the same with "16-bit Only" saved, on 1.2, 2.3 and 4.50: the BIOS says so and uses 16-bit | 3 of 3 |
| V0.4: setup from the ROM: the new line shows, changes, saves, and is used after the restart. From DOS it shows on the DC4030VL-1 and is hidden on the DC420 | pass |
| V0.4 with Windows 98 SE: 2.3 with our driver (32-bit), 4.50 with our driver and "16-bit Only", 1.2 without our driver. The same copies as for V0.3 | 3 of 3, files identical |
| V0.5: transfer rates from the ROM on five new firmwares and the previous 4.6. The figures are within 3% of the times in the emulator's log | pass |
| V0.5: transfer rates from DOS between file copies in write-back mode, on 2.3 with two drives, 4.50 and 1.3 | 3 of 3, files identical |
| V0.5: `I13TEST` on all six firmwares with read-ahead, 20 GB | 6 of 6 |

**Not tested:** real cards, 32-bit transfers on real hardware, and a 286. The memory-bus check hasn't seen a 386SX or 486SLC with
a card: no emulated board has both a 386SX and a VLB slot, and on its own (`test\BUSTIME.COM`, run on an emulated 386SX) the emulator
makes dword writes only 7% slower there, not twice as slow, so it still answers 32-bit. `BUSTIME` runs the same check from DOS on any
PC and prints both times and its answer, five times over, so it can be tried on a real 386SX.

**About `I13TEST`:** the version before 2026-12-23 could stop for ever at a buffer that ended at offset FFFEh. That was a fault in the test itself.

**Known gaps**
- The format functions (05h-07h) return an error.
- A card set to the secondary address (170h) isn't used. V4.44 doesn't do it either.
- After a failed read, the emulated card stops answering, with Promise's own firmware as well. This may be
  the emulator. The BIOS then waits and returns a timeout. Try a drive with bad sectors before trusting it.
