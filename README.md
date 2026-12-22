# CachingControllers

The study and emulation of caching IDE controllers from the 1990s: ISA, VL-bus and EISA cards with their own CPU and
cache memory. It has a list of the cards, patches that take their firmware to 128 GB drives (28-bit LBA), a new BIOS and Windows
driver for the Promise cards, and emulators that run the cards' real firmware.

**None of the new code has run on a real card yet.** Everything was tested in the emulators. Keep your original chips, and back up first.

| Part | What it is |
|---|---|
| [Cache_card.md](Cache_card.md) | Every card: CPU, IDE chip, firmware and BIOS versions, addressing, and notes. The table alone is in [Cache_card.txt](Cache_card.txt) |
| [Build](Build/) | Firmware patches for the Promise [DC200](Build/DC200/README.md), [DC420](Build/DC420/README.md), [DC4030VL](Build/DC4030VL/README.md), [DC4030VL-1](Build/DC4030VL-1/README.md), [DC4030VL-2](Build/DC4030VL-2/README.md) and [EIDE4030Plus](Build/FW46/README.md) |
| [FW46_CHANGES.md](FW46_CHANGES.md) | What the Promise patches change, and why |
| [BIOS](BIOS/README.md) | One new host BIOS for those six cards, written from scratch, with a setup screen |
| [Win95](Win95/Driver/README.md) | Windows 95/98 driver for those cards with the patched firmware, up to 128 GB |
| [Tekram](Tekram/README.md) | Firmware and BIOS patches for the Tekram DC-600C/CF/CD and DC-680C/CD/T and their BusLogic twins, and an emulator for them |
| [86Box](86Box/README.md) | The Promise cards emulated: a device for 86Box, and `pctest`, which tests a ROM without a PC |
| [NOTES.md](NOTES.md), [PLAN.md](PLAN.md) | The first findings and the plan, from before the work started |
| [deploy](deploy/README.md) | Our own programs, ready to use: the BIOS, its setup for DOS, and the Windows driver |

## The ROMs aren't here

The original ROMs belong to the card makers, and the patched ones contain their code, so neither is included. To make a patched ROM, dump
your own chips, put the files in [`Origonal/`](Origonal/README.md), and build it. The MD5s of the originals and of the results are listed, so
you can check both ends.

## Building

Run these in Git Bash from the top folder. The ROMs need [NASM](https://www.nasm.us/) and Perl.

    bash Build/build_all.sh             # all six Promise firmwares
    perl Tekram/src/build_tk.pl all     # the four Tekram ROMs
    cd BIOS && perl build_bios.pl       # the Promise BIOS and CACHESET.COM
    bash Win95/Driver/build.sh          # the Windows driver: Open Watcom 2.0
    bash 86Box/test/build.sh            # pctest: MSYS2's UCRT64 gcc
    bash Tekram/emu/build.sh            # the Tekram emulator: the same gcc

For the 86Box device, apply `86Box/device/86box-promise-cache.patch` to 86Box commit b9b4e10.

Some READMEs name folders that aren't here, such as `Images` and `Swap test`. They hold vendor files or photos.

## Licence

CC0 1.0: public domain. See [LICENSE](LICENSE). Two parts are GPL version 2 or later instead, see [COPYING](COPYING):

- **`BIOS/`** and the programs built from it, `PCBIOS` and `CACHESET.COM` in `deploy/`
- **`86Box/device/`**, which is part of 86Box
