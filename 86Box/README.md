# Promise caching VLB controllers in 86Box

An emulated DC4030VL-2 / EIDE4030Plus (and DC4030VL, DC4030VL-1) that **runs the card's real
firmware** on an emulated on-card CPU, so original and patched ROMs can be tried without a card.
How it works and how sure each part is: [DESIGN.md](DESIGN.md).

**Nothing here has been checked against a real card.** The hardware model comes from the ROMs.
A pass means the firmware's logic is right on that model. It doesn't cover timing, the drive
side of the real chips, or signal quality.

## Two ways to test a ROM

### 1. `pctest`: seconds, no PC

Plays the PC's part from the command line and checks every sector, on disks up to 128 GB.
Use it first for any firmware change.

```powershell
cd 86Box\test
```
```powershell
.\pctest.exe -s 20000 -n 1000 ..\vms\fw46lba.bin
```

| Option | Meaning |
|---|---|
| `IMAGE.BIN` or `EVEN.BIN ODD.BIN` | firmware, as a 32 KB image or an EPROM pair |
| `-s MB` | disk size |
| `-m 123` | cache modes: 1 write-back (Turbo), 2 write-through (Fast), 3 off |
| `-p clp` | CHS, LBA, Promise F2h/F3h |
| `-n N`, `-x SEED` | commands per test, random seed |
| `-r KB[,KB]` | cache RAM: 512, 2048 or 8192 per bank |
| `-w LBA,N` | one write first. `-w 262142,4` crosses a 128 MB boundary, which hangs the originals |
| `-G US`, `-f` | time between PC commands (300 µs), or almost none: both help to find races |
| `-q` | readers that go on in order, with writes in between, pauses, disk ends and repeated reads, instead of random commands |
| `-b N`, `-R N` | with `-q`: one sector in N can't be read; a soft reset after one read in N |
| `-S` | time reads in order, for 1 to 128 sectors a read |
| `-l 1`, `-t MS`, `-T MS` | log commands; every port, or every instruction, from a given time |

Original 1.2 and 2.3 firmware doesn't take LBA, so use `-p cp` with those.

### 2. 86Box: the BIOS, the setup screen and DOS

| | |
|---|---|
| Device | "Promise DC4030VL / EIDE4030Plus Caching IDE", under Storage controllers |
| Build | `vms\rebuild.ps1` installs the sources into `tree\` and builds `tree\build\src\86Box.exe` |
| Settings | firmware (one image, or even and odd chips), PC BIOS, cache size, primary/secondary strap, drive with or without LBA, log |
| Card EEPROM | `nvr\promise_cache.nvr` in the VM's folder |
| Card log | `promise_cache.log` in the VM's folder: every PC and drive command with its address |

The ROM images are files you choose. They aren't part of the program or the patch.
`device\86box-promise-cache.patch` is the change to 86Box b9b4e10.

Scripted tests (Git Bash). Each one makes a new VM, boots it, copies files in DOS, waits for the
card to go idle, then compares the disk image with the source files outside the emulator:

| Script | What it does |
|---|---|
| `vms/dostest.sh NAME FW MODE [HANDLER] [RAM]` | MS-DOS 6.22, V4.44 BIOS, 400 MB FAT16 disk |
| `vms/lbatest.sh NAME FW MODE GB NEARLBA` | Windows 98's DOS 7.1, FAT32, files placed from a chosen LBA on |
| `vms/dosall.sh`, `vms/lbaall.sh` | the tables below |
| `test/sweep.sh OUT FW...` | `pctest` over CPU speeds, cache and disk sizes and seeds, no 86Box needed |
| `vms/fat.pl` | makes, fills, lists and checks the disk images |

V4.44 has no LBA, so `lbatest.sh` puts XTIDE Universal BIOS r631 (from the 86Box ROM set) in the card's
option ROM place. XTIDE doesn't send the card its cache mode, and the card then stays in write-back
whatever the EEPROM says. `CMODE.COM` on the test floppy sends it.

## Results

Run 2026-12-20 on the builds with these MD5s (32 KB images): 4.6 LBA `5fa16f2f…`, 2.3 LBA `741c419d…`,
1.2 LBA `f37ff93a…`. Raw output is in `test/results/`.

| Milestone | Result |
|---|---|
| (a) Reset to idle | Firmware 1.2, 2.3, 4.50, 4.6 start and pass Promise's own self-tests |
| (b) Option ROM and setup | V4.44 shows "Firmware V4.5, BIOS V4.44", runs its cache memory test, and F2 setup reads the drive's identity and saves to the card's EEPROM |
| (c) DOS through the card | Passes in all three modes, see below |
| (d) Past 8 GB | Patched firmware passes with DOS 7.1 up to LBA 266,065,420 (127 GB) |

**MS-DOS 6.22, V4.44 BIOS, 400 MB disk** (32 files compared on the disk image, `dos-in-86box.txt`):

| Firmware | Write-back | Write-through | Off |
|---|---|---|---|
| 4.50, 4.6, 2.3 originals | pass | pass | pass |
| 4.6, 2.3, 1.2 patched | pass | pass | pass |
| 4.6 patched, PC BIOS's own INT 13h ("Normal") | pass | pass | pass |

The patched 4.6 was also run in write-back with other cache sizes: 512 KB, 4 MB and 8 MB, all pass.

**Windows 98 DOS 7.1 with LBA** (33 checks each, `lba-in-86box.txt`):

| Firmware | Disk, files near | Write-back | Write-through | Off |
|---|---|---|---|---|
| 4.6, 2.3, 1.2 patched | 20 GB, 8.4 GB | pass | pass | pass |
| 4.6 patched | 127 GB, 127 GB | pass | pass | pass |
| 4.6 patched | 20 GB, across 8 GB | pass | | |
| 4.6 patched | 4 GB, 0.5 GB | | | pass |
| 4.6 original | 4 GB, 0.5 GB | pass | | **fails, damages existing files** |
| 4.50 original | 4 GB, 0.5 GB | | | **fails, damages existing files** |
| 4.6, 4.50 originals | 20 GB, 8.4 GB | **fails** | | |

**`pctest`** (`patched-builds.txt`): the three patched builds pass at 400 MB, 4, 20 and 128 GB in each mode, with
CHS, LBA and F2h/F3h, and with a write across a 128 MB boundary first: 36 of 36.

`4.6-sizes.txt` and `variants.txt` are from the first patched build and an older checker. They're kept for the
originals' results. Ignore their "sector 1 was written" errors on 1.2 and 2.3: the drive self-test
rewrites LBA 1 with the same data, and the checker counted that as an error until it was fixed.

### Newer builds, and the CPU's speed

The builds of 2026-12-20 23:15 and the ones after them (`builds-tested-2.txt`, `builds-tested-3.txt` have the MD5s):

| Test | 23:15 builds | Next builds |
|---|---|---|
| `sweep.sh`: 4.6, 4.50, 2.3, 1.2, DC200 1.80 and DC420 1.3 LBA, at 12, 16, 20, 30 and 40 MHz, 512 KB and 2 MB, 400 MB and 20 GB, 3 seeds, all modes and protocols | 360 of 360 | 360 of 360 |
| 86Box, DOS 6.22: 4.6, 4.50, 2.3, 1.2 LBA, three modes | 12 of 12 | not run |
| 86Box, DOS 7.1: the same four at 20 GB in three modes; 4.6 at 127 GB, across 8 GB, and 4 GB with the cache off; 4.50 at 4 GB with the cache off | 18 of 18 | not run |
| Long CHS runs in write-back (`chs-long.txt`): 4.6 and 4.50 LBA | 240 of 240 | not run |


**An original firmware crashed.** Original 4.50, at 20 MHz with 512 KB of cache, in write-back:

    test/speed/p20.exe -s 400 -r 512 -m 1 -p cl -n 1000 -x 1 re/fw450.bin

The read-miss code at 56B6h doesn't block interrupts when the drive is busy, but still moves buffers in the
clean list (56F3h, 2334h). A new command from the PC interrupted it there and changed the same list. About three
seconds later the card stored PC data at address 0, over its interrupt vectors, and stopped. This is item 5 of
`FW46_CHANGES.md`. It isn't only an LBA problem: in long plain CHS runs the originals hung 4 times in 240 (4.50 once, 4.6 three times).

## Known limits of the model

- **Guessed:** the CPU's clock and cycle counts (the cards have an 80286 rated 12, 16 or 20 MHz), the 30 ms tick, drive delays, the size of the
  RAM at the top of the option ROM window. The full list is in DESIGN.md, marks I and G.
- **Not tried:** two cards or the secondary address in 86Box, more than one drive in 86Box (`pctest`
  covers four), 32-bit protected-mode drivers, the DC420, the DC200 in 86Box.
- **Not modelled:** the EIDE4030Plus's third IDE port, and whatever is different on the host side of the
  DC200 and DC4030VL, which use PAL logic instead of a PDC20230C.
- **Original firmware 1.2 hangs in `pctest`** in write-back and write-through. The cause wasn't found,
  so it may be the model. The patched 1.2 is built from 2.3 and passes.
