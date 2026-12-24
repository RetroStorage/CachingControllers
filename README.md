# CachingControllers

The study and emulation of caching IDE controllers from the 1990s: ISA, VL-bus and EISA cards with their own CPU and
cache memory. It has a list of the cards, patches that take their firmware to 128 GB drives (28-bit LBA), a new BIOS and Windows
driver for the Promise cards, and emulators that run the cards' real firmware.

**None of the new code has run on a real card yet.** It was tested in the emulators, except the DC-680T's firmware, which has never run at all. Keep your original chips, and back up first.

| Part | What it is |
|---|---|
| [Cache_card.md](Cache_card.md) | Every card: CPU, IDE chip, firmware and BIOS versions, addressing, and notes. The table alone is in [Cache_card.txt](Cache_card.txt) |
| [Build](Build/) | Firmware patches for the Promise [DC200](Build/DC200/README.md), [DC420](Build/DC420/README.md), [DC4030VL](Build/DC4030VL/README.md), [DC4030VL-1](Build/DC4030VL-1/README.md), [DC4030VL-2](Build/DC4030VL-2/README.md) and [EIDE4030Plus](Build/FW46/README.md) |
| [FW46_CHANGES.md](FW46_CHANGES.md) | What the Promise patches change, and why |
| [BIOS](BIOS/README.md) | One new host BIOS for those six cards, written from scratch, with a setup screen and a transfer rate test |
| [Win95](Win95/Driver/README.md) | Windows 95/98 driver for those cards with the patched firmware, up to 128 GB |
| [Tekram](Tekram/README.md) | Firmware and BIOS patches for the Tekram DC-600C/CF/CD and DC-680C/CD/T and their BusLogic twins, and an emulator for them |
| [ATronics](ATronics/README.md) | Firmware and BIOS patches for the ATronics VL-CACHE (DTC DTC2177), and an emulator for it |
| [CHIPS.md](CHIPS.md) | The chips on these cards: what each one does, its registers, and how sure we are |
| [86Box](86Box/README.md) | The Promise cards emulated: a device for 86Box, and `pctest`, which tests a ROM without a PC |
| [NOTES.md](NOTES.md), [PLAN.md](PLAN.md) | The first findings and the plan, from before the work started |
| [deploy](deploy/README.md) | Our own programs, ready to use: the BIOS, its setup for DOS, and the Windows driver |

## ROMs to burn

Each card's README says which file goes in which chip, with its MD5. Read it before you burn anything.

**Tekram and BusLogic:** the ROMs here before 2026-12-23 could damage data on the disk. If you burned one, replace it.

| Card | Files |
|---|---|
| ATronics VL-CACHE (DTC DTC2177) | [ATronics/ROM](ATronics/ROM/), see [ATronics](ATronics/README.md) |
| Promise DC200 | [Build/DC200](Build/DC200/) |
| Promise DC420 | [Build/DC420](Build/DC420/) |
| Promise DC4030VL | [Build/DC4030VL](Build/DC4030VL/) |
| Promise DC4030VL-1 | [Build/DC4030VL-1](Build/DC4030VL-1/) |
| Promise DC4030VL-2 | [Build/DC4030VL-2](Build/DC4030VL-2/) |
| Promise EIDE4030Plus | [Build/FW46](Build/FW46/) |
| Tekram DC-600C, DC-600CF, DC-600CD, DC-680C, DC-680CD, DC-680T; BusLogic BT-410A, BT-410CD, BT-510A, BT-510CD | [Tekram/ROM](Tekram/ROM/), see [Tekram](Tekram/README.md) |

The Promise files marked "32K image" are for the emulator, not for a chip.

The card makers' original ROMs aren't included. You only need them to rebuild the patched ones: dump your own chips and put the files in
[`Origonal/`](Origonal/README.md).

## Building

Run these in Git Bash from the top folder. The ROMs need [NASM](https://www.nasm.us/) and Perl.

    bash Build/build_all.sh             # all six Promise firmwares
    perl Tekram/src/build_tk.pl all     # the four Tekram ROMs
    perl ATronics/src/build_at.pl       # the VL-CACHE's firmware and BIOS
    cd BIOS && perl build_bios.pl       # the Promise BIOS and CACHESET.COM
    bash Win95/Driver/build.sh          # the Windows driver: Open Watcom 2.0
    bash 86Box/test/build.sh            # pctest: MSYS2's UCRT64 gcc
    bash Tekram/emu/build.sh            # the Tekram emulator: the same gcc
    bash ATronics/emu/build.sh          # the VL-CACHE emulator: the same gcc

For the 86Box device, apply `86Box/device/86box-promise-cache.patch` to 86Box commit b9b4e10.

Some READMEs name folders that aren't here, such as `Images` and `Swap test`. They hold vendor files or photos.

## Licence

CC0 1.0: public domain. See [LICENSE](LICENSE). Two parts are GPL version 2 or later instead, see [COPYING](COPYING):

- **`BIOS/`** and the programs built from it, `PCBIOS` and `CACHESET.COM` in `deploy/`
- **`86Box/device/`**, which is part of 86Box

The patched ROMs in `Build/`, `Tekram/ROM/` and `ATronics/ROM/` still contain the card makers' code, which isn't ours to license. Only our changes are CC0.
