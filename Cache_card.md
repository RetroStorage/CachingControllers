# Caching IDE controllers: ROMs and ATA addressing

The cards are sorted by vendor, then by the number in the name, then by the name. Promise's ISA cards come first, then the VLB cards. Tekram's letters go B, T, C, CF, HC, CD. The one-off vendors are at the bottom: Alpha Research, Datacare, Perceptive and UltraStor. The Alpha Research and Perceptive cards are waiting for more information. The ROM sets are in `Origonal\`.

Each row gives the newest BIOS and firmware we have for that card. Older versions are described in the card's section below.

**Cards whose ROMs we don't have** show the newest version The Retro Web lists. "Unknown" means neither the site nor a ROM here answers it.

**For reference only:** Douglar doesn't have these 12 cards, or the versions sold under the secondary names, and can't test them, so no ROM work is planned for them. A new ROM would need someone else with the card.
- Datacare 074012A
- Promise DC99, DC100
- Tekram DC-600B, DC-600T, DC-600C, DC-600HC, DC-600CD, DC-620B, DC-680T, DC-680C
- UltraStor Ultra 15C

**The target for every card we convert is LBA28 end to end, up to 128 GB**, in both the firmware and the BIOS. No original ROM here does that.

| Card | Bus | Secondary names | CPU | Osc | IDE chip | Firmware | Firmware addressing | Firmware patch | BIOS | Legacy BIOS | BIOS patch |
|---|---|---|---|---|---|---|---|---|---|---|---|
| ATronics ISA-CACHE | ISA | - | 188-12 | 32 MHz | ATronics IDEC-2020L | Unknown | Unknown | No | Unknown | Unknown | No |
| ATronics VL-CACHE | VLB | DTC DTC2177, ATronics CPDC200BRC | 188-12 | 32 MHz | ATronics IDEC-2020L | 4.21 | CHS | Built | V1.10 | ECHS | Built |
| ATronics VL-CACHE+ | VLB | DTC DTC2277, ATronics CPDC200BRC | 188-12 | 32 MHz | ATronics IDEC-2020L | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC2030 | ISA | Promise DriveCache | 186-12 | 25 MHz | Cirrus Logic CL-SH265 | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC2031 | ISA | Promise DriveCache | 186-12 | 25 MHz | Cirrus Logic CL-SH265 | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC2032 | ISA | Promise DriveCache | 186-12 | 25 MHz | Cirrus Logic CL-SH265 | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC99 | ISA | Promise SuperIDE | 186-12 | 25 MHz | Cirrus Logic CL-SH265 | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC100 | ISA | Promise SuperIDE | 186-12 | 25 MHz | National DPC260 | Unknown | Unknown | No | Unknown | Unknown | No |
| Promise DC200 | ISA | Promise SuperIDE | 286-20 | None | PAL logic | 1.80 | LBA | Built | V1.52 | ECHS | Built |
| Promise DC4030VL | VLB | - | 286-16 | None | PAL logic | 1.2 | CHS | Built | V1.2 | CHS | Built |
| Promise DC4030VL-1 | VLB | Promise DC4030VL r.2 | 286-12 | None | PDC20230B | 2.3 | CHS | Built | V2.2 | CHS | Built |
| Promise DC4030VL-2 | VLB | Longshine LCS-6941 | 286-20 | 28 MHz | PDC20230C | 4.50 | LBA | Built | V4.44 | ECHS | Built |
| Promise EIDE4030Plus | VLB | - | 286-20 | 32 MHz | PDC20230C | 4.6 | LBA | Built | V3.3 | ECHS | Built |
| Promise DC420 | VLB | - | 286-20 | None | PDC20230C | 1.3 | LBA | Built | None | None | Built |
| Tekram DC-600B | ISA | Datacare DI-410, Longshine LCS-6641 | 188-12 | None | ST100AII | 1.2D | CHS | No | 1.2D | ECHS | No |
| Tekram DC-600T | ISA | Tekram DC-600 | 188-12 | None | ST100AII | 1.30 | CHS | No | 1.30 | ECHS | No |
| Tekram DC-600C | ISA | Tekram GreenCache Raid | 286-20 | None | Tekram TRM600C | 2.02 | CHS | Built | 2.02 | ECHS | Built |
| Tekram DC-600CF | ISA | BusLogic BT-510A | 286-20 | 32 MHz | Tekram TRM600C | 2.09 | CHS | Built | V2.09 | ECHS | Built |
| Tekram DC-600HC | ISA | - | 286-20 | Unknown | Tekram TRM600C | Unknown | Unknown | No | Unknown | Unknown | No |
| Tekram DC-600CD | ISA | BusLogic BT-510CD | 286-20 | 32 MHz | Tekram TRM600C | 2.09 | CHS | Built | V2.09 | ECHS | Built |
| Tekram DC-620B | EISA | Datacare 9234 | 188-12 | None | ST200AEI | Unknown | Unknown | No | Unknown | Unknown | No |
| Tekram DC-680T | VLB | Tekram DC-680, DTC DTC2277, Longshine LCS-6941 r.2 | 186-16 | 25 MHz | ST300ALI | 2.02 | CHS | Unchecked | 2.02 | ECHS | Built |
| Tekram DC-680C | VLB | BusLogic BT-410A | 286-20 | 32 MHz | Tekram TRM680C | 2.05 | CHS | Built | V2.05 | ECHS | Built |
| Tekram DC-680CD | VLB | BusLogic BT-410CD, Prec. Inst. CARDVLB-C | 286-20 | 32 MHz | Tekram TRM680C | 2.05 | CHS | Built | V2.05 | ECHS | Built |
| Alpha Research S455I | EISA | - | Unknown | Unknown | Unknown | Unknown | Unknown | No | Unknown | Unknown | No |
| Datacare 074012A | ISA | - | 188-12 | 24 MHz | PAL logic | Unknown | Unknown | No | Unknown | Unknown | No |
| Perceptive EasyCache Pro | ISA | - | Unknown | Unknown | Unknown | Unknown | Unknown | No | Unknown | Unknown | No |
| Perceptive WinStor | ISA | Perceptive QuickCache | Unknown | Unknown | Unknown | Unknown | Unknown | No | Unknown | Unknown | No |
| UltraStor Ultra 15C | ISA | UltraStor U15C | Unknown | Unknown | UltraStor USC0x0 | Unknown | Unknown | No | Unknown | Unknown | No |

**How the versions were read** (Promise cards):
- **Firmware:** bytes 41h–42h of the firmware, major then minor. R4.50 holds `04 05` and R4.6 holds `04 06`.
- **BIOS:** the version text at offset 18h of the BIOS ROM.

**What the columns mean:**
- **Bus:** ISA is 16-bit, EISA and VLB are 32-bit. From The Retro Web.
- **Secondary names:** other names the same card was sold or listed under. Tekram and Promise names come first, so a BusLogic card that matches a Tekram is listed here and has no row of its own. DTC's two cards are listed under their makers' names. "DTC2277" is on two rows because DTC sold an ATronics and a Tekram under it.
- **CPU:** the card's own processor, which runs the firmware. From The Retro Web. The table drops the maker and the "80", so 286-20 is a 20 MHz 80286. The full part numbers:
  - **186-12:** Intel N80C186-12 (Promise DC99, Promise DC2031, and assumed for the DC2030 and DC2032)
  - **186-16:** AMD N80C186-16 (Tekram DC-680T)
  - **188-12:** AMD 80C188-12 (ATronics VL-CACHE+); AMD N80C188-12 (Datacare 074012A, Tekram DC-600B, Tekram DC-600T, Tekram DC-620B); Intel N80C188-12 (ATronics VL-CACHE, and assumed for the ISA-CACHE)
  - **286-12:** AMD N80L286-12/S in Douglar's photo, Siemens SAB80286-12 in another (Promise DC4030VL-1)
  - **286-16:** Siemens SAB80286-16 (Promise DC4030VL)
  - **286-20:** Harris CS80C286-20 (Promise DC200, Promise DC420, Promise DC4030VL-2, Promise EIDE4030Plus, Tekram DC-600C, Tekram DC-600CF, Tekram DC-600HC, Tekram DC-600CD, Tekram DC-680C, Tekram DC-680CD)
- **Osc:** the oscillator on the card, a metal can or a small black part marked "SG531". The Promise cards and the ATronics VL-CACHE (DTC2177) are from Douglar, the rest from photos on The Retro Web, the Promise DC2031 included. The ISA-CACHE's, DC2030's and DC2032's are assumed.
  - **With one:** an 80286 or 80188 runs at half its input clock, so if the oscillator feeds the CPU directly, the DC4030VL-2 runs at 14 MHz and the EIDE4030Plus at 16 MHz. It would put the ATronics VL-CACHE at 16 MHz, above its CPU's 12 MHz rating, so that card probably divides the clock or uses the oscillator for something else. The BusLogic cards and later Tekrams would run at 16 MHz.
  - **None:** these cards only have the small oval crystal normally used by a floppy controller. (The DC-600C has one too, but no floppy controller, so there it must do something else.) Their CPU clock probably comes from the VLB or ISA bus, which would make the card's speed depend on the motherboard's.
  - None of this has been measured. Checking the CPU's clock pin on a card would settle it.
- **IDE chip:** the IDE interface chip. For the Promise cards, from Douglar, who has them. For the others and the DC2031, from The Retro Web, which calls the ATronics part "cache support logic". The ISA-CACHE's, DC2030's and DC2032's are assumed. The later "Green Cache" Tekrams use the TRM600C on ISA and the TRM680C on VLB (Douglar). BusLogic's versions have the BA65C10 (ISA) or BA69C10 (VLB) instead. The DC-600CD's chip is assumed: the only photo is of the BT-510CD, with a BA65C10.
- **Firmware addressing:** the best addressing the card's firmware accepts and passes to the drive.
  - **CHS:** no LBA. On the Promise cards, the firmware passes the whole cylinder number to the drive, so cylinders above 1023 get through.
  - **LBA:** accepts LBA commands, and CHS too. The firmware checks the LBA bit in the drive/head register (`test bl,40h`). With the cache on, it's safe only up to 8 GB, because the cache tag holds just 24 bits of the sector number.
- **BIOS patch / Firmware patch:** the state of our LBA28 (128 GB) version.
  - **No:** not started.
  - **Built:** passes in the emulated card, not tried on a real one.
  - **Unchecked:** built, but never run, not even in the emulator.
  - **Tested:** works on a real card.
  - The other columns describe the original ROMs. The patched files are listed under "Common to the Promise cards" and "LBA28 ROMs for the 2.0x cards" (Tekram).
- **Legacy BIOS:** the INT 13h addressing the card's own BIOS offers.
  - **None:** the card has no BIOS, so the motherboard BIOS decides.
  - **CHS:** no translation, limited to 1024 cylinders (504 MB).
  - **ECHS:** translated CHS, up to about 8 GB. The BIOS sends it to the drive as LBA or as the drive's real CHS.
- **No INT 13h extensions:** no BIOS in the set handles functions 41h–48h, so INT 13h stops at about 8 GB.

## Common to the Promise cards

- **Firmware:** an even/odd (E/O) EPROM pair for the card's own x86 CPU. The reset vector is `JMP F800:7C2C`, the code is the top 32 KB, and the 16-bit word sum is 0000h.
- **Host BIOS (X ROM):** an option ROM at C8000h–DC000h with setup (F2), the cache memory test, and INT 13h. The byte sum is 00h. The DC420 has none, and the EIDE4030Plus's is Promise's generic EIDE BIOS, without the cache setup or memory test.
- The firmware's version bytes (40h–44h) are copied into the setup data the host BIOS reads. Byte 40h is the board type:

  | Board type | Firmware |
  |---|---|
  | `20h` | DC200 1.60 and 1.80 |
  | `40h` | DC4030VL 1.2 |
  | `41h` | DC4030VL-1 2.3 |
  | `43h` | DC4030VL-2 4.50 and EIDE4030Plus 4.6 |
  | `45h` | DC420 1.3 |

  The host BIOS prints the version after "Firmware V" and doesn't otherwise test these bytes.
- **IDE interface chip:** it sits between the card and the PC, and there are three kinds. It doesn't affect LBA, drive size or caching.
  - **PDC20230C** (DC420, DC4030VL-2, EIDE4030Plus): has a speed register that software can set.
  - **PDC20230B** (DC4030VL-1): the older version, with **no speed register**. A plain card with this chip sets its speed with jumpers.
  - **PAL logic** (DC200, DC4030VL): no speed register either. The DC200 is ISA, so it uses 16-bit data only.
  - **32-bit data:** the DC4030VL (PAL) seems to have it on all the time. V1.2 moves 32-bit data and never reads 1F2h three times in a row to turn it on. V2.2 (DC4030VL-1) and V4.44 do, because the PDC20230B and C need it: on a plain PDC20230B card, 32-bit reads without it gave wrong data (`CHIP-LIST.md` in the VLB project). V1.52 (DC200, ISA) uses 16-bit data only. Our BIOS and driver do the three reads and then test 32-bit data on every VLB card, and use 16-bit if the test fails. Since BIOS V0.4 the setup has "Data Transfers: Auto or 16-bit Only", and Auto also gives 16-bit on a PC with a 16-bit memory bus, as V2.2 does.
  - **The speed register** is set by V4.44 (DC4030VL-2) and V3.3 (EIDE4030Plus), and by our BIOS on those two cards. V1.52, V1.2 and V2.2 never touch it.
  - **The emulator models only the PDC20230C** on the PC side, so the DC200, DC4030VL and DC4030VL-1 have had less of a test there.
- **Cache chip:** the Promise cards with an 80286 have a PDC20130A. The 80186 ones (DC99, DC100, DC2031, and probably the DC2030 and DC2032) have the older PDC20030A (The Retro Web).
- **Order of the cards,** from Promise's [FCC filings](https://fccid.io/JJL). The DC203x cards came before the DC100, and they're larger (Douglar).

  | FCC ID | Date | Card |
  |---|---|---|
  | [JJLDC2032A](https://fccid.io/JJLDC2032A) | Feb 4 1992 | DC2032, "Caching Disk Controller/Multi I/O Card" |
  | [JJLDC2040A](https://fccid.io/JJLDC2040A) | Feb 19 1992 | [DC2040](https://theretroweb.com/expansioncards/s/promise-drivecache-dc2040), an ISA SCSI caching card, so not in this project |
  | [JJLDC2100A](https://fccid.io/JJLDC2100A) | Jul 31 1992 | DC100, from the back of the card |
  | [JJLDC420A](https://fccid.io/JJLDC420A) | Jul 20 1993 | DC420 |
  | [JJLEIDE4030PLUS](https://fccid.io/JJLEIDE4030PLUS) | Mar 22 1995 | EIDE4030Plus |

  - The list has nothing under the names DC99, DC200, DC2030, DC2031 or DC4030VL.
  - The DC99M in The Retro Web's photo has chips dated early 1992 and the DC2031 has 1991 ones, so the DC99M is probably the later card too.
- The firmware emulates the IDE registers at 1F0h. It reaches the drive through its own ports `40h`–`4Eh`.
- **IDENTIFY** is passed through from the drive, except that all but 1.2 and 2.3 clear the low byte of word 47 (no READ MULTIPLE). No firmware edits word 49 (LBA supported).
- **Cache-off address bug:** with the cache off, the firmware trims the cylinder to 11 bits (`and [si+4],7FFh`) on both reads and writes. With LBA, that drops address bits 19-23, so anything above 256 MB goes to the wrong sector. With CHS, the same happens above cylinder 2047 (about 1 GB). Every firmware here has both masks except DC200 1.60. The original 1.80 and 4.6 both show it in the emulator.
- **Cache tag limit:** the tag holds a 24-bit sector number, so sectors 8 GB apart share a cache entry. Every original firmware here has this limit; the patched builds remove it.
- **128 MB write hang:** a write that crosses a 128 MB boundary can hang the card. 2.3 and 4.6 both do it in the emulator, and the DC200's 1.80 has the same code. The patched builds fix it.
- **8 GB write hang, in our builds before 2026-12-21:** a cached write across a multiple of 8 GB could hang the card. Only use firmware with the MD5s in the current READMEs.
- **Three more faults in the originals,** all rare and fixed in the patched builds (items 5 to 7 in FW46_CHANGES.md):
  - A read miss while the drive is busy can damage the cache lists.
  - The flush can read one entry past its table and write garbage to a wrong address.
  - A fast PC can get the previous command's data.
- **What stays in the cache:** the originals don't count a fully cached read as use, so FAT and directory sectors drop out as fast as anything else. The patched builds keep data that is read again (item 10 in FW46_CHANGES.md). No firmware here, Promise or Tekram, looks at partitions, the FAT or deleted files.
- **Read-ahead:** the originals read only the sectors asked for. The patched builds read up to 32 sectors ahead once the PC reads in order (item 12 in FW46_CHANGES.md). Tekram's firmware reads on to the next 32-sector boundary after three or four reads in a row.
- **Drive speed:** the firmware shows no way to set the drive's timing, and never asks a drive for a faster PIO mode. The chips' registers, and what we know of each card's speed, are in CHIPS.md.
- **`F2h`/`F3h` limit:** at most 255 sectors. A count of 0 (256) crashes the card's CPU in the originals, so a new BIOS must split larger requests.
- **Patched firmware so far** (all pass in the emulated card, none tried on a real one):

  | Card | Files |
  |---|---|
  | DC200 | `Build\DC200` |
  | DC420 | `Build\DC420` |
  | DC4030VL | `Build\DC4030VL` |
  | DC4030VL-1 | `Build\DC4030VL-1` |
  | DC4030VL-2 | `Build\DC4030VL-2` |
  | EIDE4030Plus | `Build\FW46` |

- **Patched builds** keep the original version number. They carry an `L` in byte 43h, which the new BIOS looks for.
- **A Windows driver needs firmware from the current READMEs:** older patched builds can leave it waiting on a read above 8 GB (item 9 in FW46_CHANGES.md).
- **New BIOS:** one ROM for all six cards, with one setup screen: `BIOS\README.md`. Use V0.3 or later: the older ones and their `CACHESET` could lose data still in the cache. It passes in the emulated PC and hasn't been tried on a real one. The DC420 has no BIOS socket, so it uses `CACHESET.COM` from DOS, or the ROM in another card's socket.
- **Windows 95/98:** our driver for the patched firmware, up to 128 GB, is in `Win95\Driver`. It works in Windows 98 SE in the emulated PC and has not been tried on a real one. Promise's driver is in `Win95\Promise`, and the notes on both are in `Win95\DRIVER_NOTES.md`.

## The Tekram family (BusLogic, Datacare, DTC, Longshine, Tekram)

Most of these cards are one design that grew over time. The IDE chip shows the generation and the bus:

| Generation | ISA | EISA | VLB |
|---|---|---|---|
| **1991-93:** 80188 or 80186 | ST100AII or TRM168: Tekram DC-600B, DC-600T | ST200AEI: Tekram DC-620B | ST300ALI: Tekram DC-680T |
| **1993 on:** 80286, "Green Cache" | TRM600C or BA65C10: Tekram DC-600C, DC-600CF, DC-600CD | - | TRM680C or BA69C10: Tekram DC-680C, DC-680CD |

- **Not in the family:** the ATronics cards (DTC2177 and DTC2277) have ATronics' own chip, but the VL-CACHE runs a version of Tekram's first-generation firmware (see its section). The Datacare 074012A is built from plain logic chips, so it may be an older Datacare design.
- **Datacare came first on the labels:** the ROMs on the DC-600B and DC-620B say "1991 Datacare International", and the DC-600T's say "1992 Tekram".

### What the model letters mean

From Douglar:

| Letter | Meaning | Cards |
|---|---|---|
| B or T | First generation: an 80188 or 80186 and a first-generation IDE chip. No power saving and no RAID-1. | DC-600B, DC-600T, DC-620B, DC-680T |
| C | Second generation, "Green Cache": a 20 MHz 80C286, the TRM600C (ISA) or TRM680C (VLB), RAID-1 mirroring, power management, and BIOS drive translation up to 4 GB per drive. | DC-600C, DC-680C |
| F | Adds a two-drive floppy controller, on ISA cards where the C model has none. | DC-600CF |
| HC | A minor board revision or an OEM or bulk run, left out of the main retail manual. | DC-600HC |
| CD | Adds a third IDE connector for up to two ATAPI CD-ROM drives. | DC-600CD, DC-680CD |

What the ROMs here show:
- **Power saving fits.** "Green Cache Mode", the power-saving setting, is in the 2.0x ROMs of the C, CF and CD cards, and not in the B or T ROMs.
- **Mirroring doesn't fit.** The DC-600B's 1.2D and DC-600T's 1.30 firmware already offer "Mirror of C" and "Mirror of D". The 2.0x ROMs add mirror verify and repair screens.
- **Drive translation:** both generations have the "track remapping" option for drives over 528 MB.
- **The DC-680T doesn't fit the letters:** its 2.02 ROM is second-generation code (see "How alike the ROMs are").
- **The DC-600HC is probably first generation:** the ROMs group it with the older cards ("DC-600T/B/HC"), which fits an HC being a run of the DC-600B or DC-600T.

### BusLogic and Tekram twins

- **They're the same design under two names.** The boards in the photos have matching layouts, and the two ROMs here share one list of card names: DC-600T/B/HC, DC-620B, DC-680(T), DC-600C, DC-680C, DC-690, DC-690B, BT-510A, BT-410A, BT-910A, LCS-6641 and DC-600CF.
- **Who rebranded whom isn't settled.** Douglar's note says the later Tekrams are BusLogic rebrands. The ROMs point the other way: both, including BusLogic's own V2.05, say "Copyright 1993 Tekram Technology".

  | Tekram | BusLogic | Bus | What matches |
  |---|---|---|---|
  | DC-600CF | BT-510A | ISA | photos, and one ROM covers both |
  | DC-600CD | BT-510CD | ISA | the drawings show the same layout (no DC-600CD photo) |
  | DC-680C | BT-410A | VLB | photos |
  | DC-680CD | BT-410CD | VLB | photos |

- **The CD models are the "B" boards:** 1002313B is the BT-410CD and 1002323B is the BT-510CD. Both are printed "BT-410A" or "BT-510A" and have one more 40-pin connector than the "A" boards.

### How alike the ROMs are

Compared on 2026-12-21. Each figure is the share of short code sequences found in both ROMs, ignoring addresses and constants.

| ROM | IDE chip | CPU | Like BA65C10 (BT-510A 2.06) | Like BA69C10 (BT-410A 2.05) |
|---|---|---|---|---|
| DC-600CF 2.09 | TRM600C | 286 | 99% | 95% |
| DC-600C 2.02 | TRM600C | 286 | 96% | 94% |
| DC-680T 2.02 | ST300ALI | 186 | 91% | 90% |
| DC-680T 1.50, DTC2277 1.40 | ST300ALI | 186 | 8% | 8% |
| DC-600B 1.2D, DC-600T 1.30 | ST100AII | 188 | 8% | 7-8% |

- **The code generation follows the version, not the IDE chip.** Every 2.0x ROM is the same program, built for its chip and CPU. The 1.x firmware is an older, different program.
- **The BA65C10 is almost certainly the TRM600C:** Tekram's DC-600CF ROM is made for both cards, and the boards match.
- **The BA69C10 is most likely the TRM680C** in the same way. Tekram's VLB cards have the TRM680C (Douglar), BusLogic's have the BA69C10, the boards match, and BusLogic's own BT-410A ROM lists the DC-680C by name. No ROM from a TRM680C card has been compared yet.
- **The ST300ALI got the new program too,** in 2.02. So the LBA28 patches are nearly the same for every 2.0x ROM.
- **The two 1.x firmwares are related:** ST300ALI 1.40 is 78% like ST100AII 1.2D, and the BIOS chips are 94-96% alike.
- **All of them are CHS only,** like the BusLogic ones, with a "track remapping" option for drives over 528 MB.
- **Limit:** our BA65C10 ROM is Tekram's own file for the DC-600CF. BusLogic's own 2.01 and 2.04 for the BT-510A weren't compared. The BA69C10 ROM is BusLogic's.

### LBA28 ROMs for the 2.0x cards

Built on 2026-12-22, in `Tekram\`. `Tekram\README.md` has the files, MD5s, limits and tests.

- **One source, four builds:** DC-600CF and CD, DC-600C, DC-680C and CD, and DC-680T. The programs match, but the IDE chips have their registers at different addresses, so one ROM can't serve all of them.
- **Drives up to 128 GB,** in the firmware, the BIOS and the setup utility. Drives up to 4 GB keep their geometry.
- **Emulator only.** The DC-680T's firmware hasn't run at all.
- **The ISA and VLB chips have different registers,** going by the ROMs, so don't swap the ISA and VLB files. The VLB build is from BusLogic's V2.05, for the BA69C10. It should suit Tekram's TRM680C cards too, if that's the same chip. Tekram's own DC-680C V2.09 would confirm it.
- **Uncached reads stream** in the DC-600C, DC-600CF and DC-680CD files: the first sector reaches the PC after 0.8 ms instead of 7.7, and 64 sectors take 9.3 ms instead of 11.5 (emulator, quick drive). Not in the DC-680T's.
- **Bugs found in Tekram's firmware and fixed:** the cache could return a wrong sector (rare), a mirror could hang or lose data when its first drive died, and the 16K cache line never worked.
- **Not covered:** the 1.x cards (DC-600B, DC-600T, and the older DC-680T ROMs), which run a different program.

## ATronics ISA-CACHE

- **16-bit ISA card.** Its full name is ATI-IDEAL ISA-CACHE. Assumed to be the VL-CACHE (DTC2177) in ISA form (Douglar), so the CPU, oscillator and IDE chip in the table are the VL-CACHE's. There's no photo to check them.
- **Total Hardware 99 supports that:** its [ISA-CACHE](https://th99.classic-computing.de/c/A-B/20874.htm) and [VL-CACHE](https://th99.classic-computing.de/c/A-B/20873.htm) pages give the same size, connectors, jumpers and BIOS addresses. Both take four IDE drives. The ISA card has four memory banks of one SIMM each, the VLB card two banks of two.
- **ROMs:** none here, and the versions are unknown.

## ATronics VL-CACHE

- **32-bit VLB card**, full name ATI-IDEAL VL-CACHE, also sold as the DTC DTC2177. The Retro Web calls it the DTC2177A. The board is printed CPDC200BRC. The name match: this card's firmware calls itself "IDEal VL Cache Controller", and Total Hardware 99 describes the VL-CACHE as a VLB card with two IDE connectors and no floppy. DTC is Data Technology Corporation. It has an Intel 80188-12 and an ATronics IDEC-2020L chip.
- **New ROMs: firmware 4.30 and BIOS 1.20 for LBA up to 128 GB.** Tested in an emulator, not on a card yet. Files, limits and the bugs they fix: [ATronics](ATronics/README.md). The rest of this section is about the original ROMs.
- **ROM set:** `data-technology-corporation-dtc2177a`:
  - `2177 bios 1.10.BIN`: 16 KB, checksum valid. It calls itself "ATI-DC100, BIOS V.1.10" (1992).
  - `2177 firmware 4.10.BIN`: 32 KB, complete since Douglar's new dump of 2026-12-23. Its checksum is valid, and the upper half matches the old 16 KB dump.
- **The firmware is version 4.21, September 6 1994.** That's what it reports, and what the setup's FIRM-VER line should show. The 4.10 in the file name is probably from the BIOS-VER line, which is fixed text ("4.10, 1994-JUN-27").
- **It's Tekram's first-generation firmware**, rewritten for the ATronics chip. About 70% of its instructions match the DC-680T's 1.50.
- **BIOS:** for drives above 1024 cylinders it halves or quarters the cylinders and scales up the heads, so it's ECHS up to about 4096 cylinders (2 GB).
- **Firmware addressing:** CHS only. The card ignores the LBA bit and always sends CHS to the drives. But it passes the drive's IDENTIFY data on unchanged, so a driver can think LBA works. **Don't use an LBA driver on this card.**
- **Slow without its own BIOS:** the BIOS uses two special commands (B2h and B3h) that move 32 bits at a time. For the normal read and write commands, the card's CPU rearranges every sector byte by byte. We estimate about 100 KB/s that way, for anything that bypasses the BIOS, such as a Windows 95 or NT disk driver.
- **"Optimized for" in the setup does something here:** the 33 MHz choices change a chip setting. The DC-680T's 1.50 ignores it. On a 33 MHz bus, pick a 33 MHz line.
- **Bugs in the original firmware** (found by reading the code and in the emulator, not tried on a card; the full list is in the README of the new ROMs):
  - **IDENTIFY can destroy data.** The drive's answer is stored over a sector that belongs to the cache. If that part of the cache is waiting to be written, the wrong data goes to the disk. It's the same kind of fault we fixed in the later Tekram ROMs. The DC-680T's 1.50 refuses the command, so it's safe there.
  - A read can start a second write-back while one is running, because one jump is missing. It's rare, but a write can go wrong. The other first-generation Tekram ROMs have the jump.
  - With write through on, a write right behind a read can lose a sector.
  - With hot fix on for drive D and two or more bad sectors, normal reads and writes overwrite the end of the bad-sector list.
- **Bugs in the original BIOS:**
  - After a drive change the PC can end up with no disks: whether new drives are kept depends on a leftover value in memory.
  - With hot fix on for drive D, every start stops with "not initialized", even when it is.
- **Open question: board revisions.** Whether there were A and B versions of the board isn't settled. Until it is, the DTC names here are plain DTC2177 and DTC2277, for this card and the VL-CACHE+.

## ATronics VL-CACHE+

- **32-bit VLB card: the VL-CACHE with floppy added.** The "+" is our own way to tell them apart: both boards are printed CPDC200BRC. The plain one leaves the floppy connector and chip off.
- **Also sold as the DTC DTC2277.** The Tekram DC-680T was sold under that number too, and is a different card.
- Douglar's note says it adds serial and parallel ports. **The photo shows only two IDE connectors and floppy**, and no ports on the bracket.
- **ROMs:** two chips, labeled "VIC41-F" and "VIC41-B" ©1995. The VL-CACHE's have the same labels, ©1994. The Retro Web has no copy.

## Promise DC2030

- **16-bit ISA card** for two IDE drives and two floppy drives, sold under the DriveCache name.
- **The CPU, oscillator and IDE chip in the table are the DC2031's.** Douglar takes the three DC203x cards to be one design with different ports. No photo of this one is known.
- **It's the least certain of the three.** [Total Hardware 99](https://th99.classic-computing.de/c/P-R/20168.htm) and [The Retro Web](https://theretroweb.com/expansioncards/s/promise-drivecache-dc2030) show other differences from the DC2031: a connector for a memory card, 16 SIMM sockets instead of 4, different jumpers, and a second IDE connector for caching the motherboard's own IDE port.

## Promise DC2031

- **16-bit ISA card** for two IDE drives on one connector, two floppy drives and a floppy tape drive, with up to 16 MB of cache in 4 SIMMs. Sold under the DriveCache name.
- **Chips,** from the list and photo on [The Retro Web](https://theretroweb.com/expansioncards/s/promise-drivecache-dc2031): an Intel N80C186-12, a Cirrus Logic CL-SH265 disk controller, a Promise PDC20030A cache chip, a GoldStar GM82C765B floppy controller (the site lists it as an NEC µPD765, the type it's compatible with) and a 25 MHz oscillator. The DC99 has the same CPU, disk controller, cache chip and oscillator speed, so the firmware we patched probably won't fit this card either.
- **ROM labels in the photo:** P11106-E and P11106-O (firmware) and P11105-X (BIOS), all 1992. The chips are dated 1991. No dump is known, so the versions and addressing are unknown.
- **Drive limit:** [Total Hardware 99](https://th99.classic-computing.de/c/P-R/20169.htm) lists 16 heads and 2048 cylinders, about 1 GB, for all three DC203x cards.

## Promise DC2032

- **16-bit ISA card: a DC2031 with more ports.** It has a second IDE connector, for four drives in all, plus one parallel and two serial ports. The floppy, floppy tape and 4 SIMM sockets are the same.
- **The CPU, oscillator and IDE chip in the table are the DC2031's** (Douglar). [The Retro Web](https://theretroweb.com/expansioncards/s/promise-drivecache-dc2032) and [Total Hardware 99](https://th99.classic-computing.de/c/P-R/20170.htm) have only a drawing.

## Promise DC99

- **16-bit ISA card**, also called the DC99M and the SuperIDE, with one IDE connector and up to 8 MB of cache.
- It's an older design than our other Promise cards: an 80186, a Cirrus Logic CL-SH265 disk controller and a Promise PDC20030A cache chip. So the firmware we patched probably won't fit it.
- The Retro Web's photo shows a 25 MHz oscillator, board number 41208900 rev. A and ROM labels P99220-E and P99220-O (1991).
- **ROM:** none on The Retro Web.
- **Memory:** the DC99M has four Panasonic MN41C4256 chips on the board (512 KB) and two SIMM sockets. A plain DC99 would have four SIMM sockets instead (Douglar), as with the DC200M and DC200.
- **The photo, board number, ROM labels and 8 MB limit here are the DC99M's.** No photo of a plain DC99 is known.

## Promise DC100

- **16-bit ISA card** for two drives, with floppy, serial and parallel ports. The Retro Web has only a drawing and a jumper manual, and no ROMs.
- **Chips**, from the photo in `Images\promise superide.webp`: an AMD 80C186-12, a National DPC260 (taken to be the disk controller: it sits where the DC99 has its Cirrus Logic chip), a Promise PDC20030A cache chip, a Winbond W83757F for the floppy and other ports, and a 25 MHz oscillator.
- The board says only "SuperIDE", with number 41210000 rev. B on the front. The back has 40210000 rev. B and FCC ID JJLDC2100A, which gives "DC2100A" as the product code. We take it for the DC100 because its ports, jumpers and connectors match the drawing.
- **ROM labels:** P99221-E and P99221-O (1992). The DC99's are P99220, so the two cards may well share a firmware family. No dump of either is known.
- **Memory:** one NEC 424260-80 chip on the board (512 KB) and two SIMM sockets, both filled in the photo.

## Promise DC200

- **16-bit ISA card**, with a Harris 80C286-20 and the same PDC20130A cache chip as the other 80286 Promise cards. It has two IDE connectors and four 30-pin SIMM sockets.
- **Also sold as the Promise SuperIDE** (Douglar), like the DC99 and DC100.
- **DC200M:** a version with one of the two memory banks in chips on the board; the DC200 has SIMM sockets for both (Douglar).
  - The other "M" cards fit that pattern. The photos of the DC99M and of the card we take for the DC100, also called the DC100M, show 512 KB of chips on the board and one bank of two SIMMs. So the "M" probably means memory on the board.
- **ROM sets:** `Promise DC200\dc200\v1.80` and `v1.60`. Both come with the same BIOS, V1.52.
  - Each file is 32 KB, with its code in the top 16 KB.
  - Firmware 1.80 has a valid checksum (word sum 0000h). **1.60 sums to 7A00h, not zero**, so that dump may have an error. Use 1.80.
- **Firmware 1.80 is a close relative of the DC4030VL-2's 4.50:** about 82% of it matches 4.50 and 4.6. The command tables are at the same addresses, and it handles the same `F2h`/`F3h` commands. It doesn't use ports `52h`-`58h`.
- It accepts LBA, with the same 8 GB cache limit and cache-off bug as 4.50.
- **BIOS V1.52:** translates to LBA (`E0h | drive`) and converts back to CHS for drives without LBA. Reads and writes use `F2h`/`F3h` with 16-bit transfers. Function 08h stops at 1024 cylinders. There are no INT 13h extensions, so it stops at about 8 GB.
- **Getting to 128 GB:** the best candidate after 4.6.
  - **Firmware:** built, in `Build\DC200`. It passes in the emulated card up to 128 GB, and hasn't been tried on a real card.
  - **BIOS:** needs the new INT 13h. An ISA card also needs 16-bit transfers, and the PC may be a 286, so a 386-only BIOS could leave some machines out.

## Promise DC4030VL

- **ROM set:** `promise-4030vl-bios-v1-2`: three 27C128 EPROMs.
  - BIOS V1.2 (P43102, 1992, 12 KB)
  - firmware 1.2 (P43102)
- On the setup screen and in the memory test, the ROMs call the card "DC-4030VL".

- **CPU:** The Retro Web says Siemens SAB80286-16, but its photo shows an AMD N80L286-12. Cards may differ.

**BIOS (V1.2)**
- In "Fast" or "Turbo" mode it hooks INT 13h and handles functions 02h, 03h and 0Ch itself. Everything else goes on to the old handler.
- There's no translation, and function 08h stops at 1024 cylinders. Setup warns that the OS "may not see the full capacity".

**Firmware (1.2)**
- It passes the full 16-bit cylinder to the drive, so ECHS needs only a BIOS patch.
- It strips the drive/head register to the head number as soon as a command arrives, and has no LBA branch.
- The step that turns CHS into a cache block number is the same code as 4.50's, just without the LBA branch in front.

**Hardware:** at reset it writes a word to port `50h`, which also sets `51h`, then reads its settings EEPROM through `50h`. That differs from the DC4030VL-2, so the DC4030VL-2's firmware probably won't run on this board.

**Firmware bugs:** in the emulator, 1.2 hangs or returns old data when commands come quickly. 2.3 doesn't.

**Getting to 128 GB**
- **Firmware:** built, in `Build\DC4030VL`. It's 2.3's code with 1.2's board set-up, plus LBA. It hasn't been tried on a real card.
- **BIOS:** built, in `BIOS`. Use V0.3: V0.1 saves the wrong ROM address on this card.

## Promise DC4030VL-1

- **ROM set:** `dc4030vl-1-43205`: three 27C128 EPROMs.
  - BIOS V2.2 (P43204, 1993, 14 KB)
  - firmware 2.3 (P43205)
  - The Retro Web also has a photo of a card with older ROMs (P43202-E, -O and -X). We don't have those.
- On the setup screen and in the memory test, the ROMs call the card "DC-4030VL", like the DC4030VL's.
- **IDE interface chip: a PDC20230B** (1993), read from Douglar's photo. The other three PDC20230 cards have the C.
  - The other card on The Retro Web seems to have the B too: the last character is blurry, but the part code below it is the same (`4L02F2602`).
  - It has no speed register, so there is no bus speed setting for this card. V2.2 has none, and our BIOS doesn't offer one.
  - 32-bit data needs three reads of `1F2h` in a row after each command, with interrupts off. V2.2 and our BIOS both do that.
- **Oscillator:** the board has a place for a 32 MHz one (OSC1), but it's empty in one of The Retro Web's photos and under the warranty sticker in the other. The small crystal (X1) is 24 MHz and sits next to the floppy chip.
- **Close to the DC4030VL:**
  - The same cache chip, and the same way for the firmware to use it: the same start-up (word write to `50h`, EEPROM on `50h`) and the same ports. Firmware 2.3 only adds an `in` from `07h` and an `out` to `4Bh`.
  - The same addressing: the BIOS and firmware work as described for the DC4030VL.
  - Firmware 2.3 differs from 1.2 only in its interrupt fixes and a few board lines: the version bytes, BIOS address setting 1 or 4 being moved to 7, and jumpers read on port `50h`.
- **Firmware 2.3 addresses:** the CHS step that turns an address into a cache block number is at `1166h` and `599Ah`.
- **Swap test:** `Swap test\` has images for trying the DC4030VL-2's 4.50/4.6 firmware and V4.44 BIOS on this board. It's expected to fail because the chips differ.

**Getting to 128 GB**
- **Firmware:** built, in `Build\DC4030VL-1`. It hasn't been tried on a real card.
- **BIOS:** built, in `BIOS`. It hasn't been tried on a real card.

## Promise DC4030VL-2

- **Also sold as the Longshine LCS-6941.** One of the BIOS files here carries that name. An earlier LCS-6941 is a different card, the Tekram DC-680T.
- **ROM set:** `promise-dc4030vl-2-lba-bios`:
  - BIOS V4.44 ("bugfixed", 27C128)
  - firmware 4.50 (27C512 E/O; only the top 16 KB of each chip is used)
  - `bios.bin`: BIOS **V4.4**, OEM-branded **Longshine Electronics LCS-6941** ("IDE Caching LCS-6941", "Setup Utility V4.4 Longshine Electronics Corp."). It's 14 KB and its checksum is valid. Its addressing is the same as V4.44's. It's probably the release before the 4.44 "bugfixed" one. About 12.6 KB differ from V4.44, mostly the moved text and branding.

**BIOS (V4.4 / V4.44)**
- It uses a translated drive table (`A0h` signature). Each request's CHS is turned into a sector number, then sent to the drive with the LBA bit set (drive/head `E0h | drive`), or converted to the drive's real CHS.
- It sends commands through `1F7h`, using Promise's own commands `F2h`–`F4h`.
- Function 08h reports the translated geometry. There are no INT 13h extensions.
- Setup warns when the motherboard BIOS has LBA on, or when the drive doesn't support LBA.

**Firmware (4.50)**
- It checks the LBA bit before each CHS step and uses the address directly as the block number.
- It marks an LBA command with bit 2 of the drive byte, which becomes bit 6 (LBA) of drive/head when the command goes to the drive.

**Hardware:** at reset it programs registers `52h`–`58h` (the "50 MHz" and dual-controller options). It's a newer chip than the one on the DC4030VL and DC4030VL-1.

## Promise EIDE4030Plus

- **ROM set:** `eide-4030-r4-6-bios`:
  - firmware **4.6** (`4030_R4.6_EVEN.bin` / `_ODD.bin`, 27C512; code in the top 16 KB of each chip)
  - BIOS **V3.3** (`eide4030.BIN`, 16 KB, checksum valid)

**BIOS (V3.3)**
- **It's Promise's generic EIDE BIOS, not a caching-card BIOS.**
  - Its text reads "EIDE2300 External BIOS V3.3" (1995), and it asks "BIOS Mode Select: [T]urbo [F]ast or [N]ormal".
  - It has none of the DC4030 BIOSes' cache setup screen, cache memory test or EEPROM handling.
  - It talks to the card only with standard IDE commands through `1F0h`–`1F7h`, not Promise's `F2h`–`F4h`.
  - It sets multiple-sector mode on each drive, and has a table of drive models (Quantum, Conner and others) for that.
- **The same build as the generic V3.3 ROM elsewhere.** Promise's VG4 / SIIG VL4 card (PDC20230, no cache) uses V3.3 too: `Images\Other\promise_vg4_external_bios_v3.3.zip` holds `siig vl4.BIN`, whose top 16 KB is that ROM. This file differs from it in about 4.6 KB, so it's a separate build, probably set up for this card.
- **Its addressing is the same as V4.44's:**
  - It uses a translated drive table (`A0h` signature, checked at `081Dh`).
  - For translated drives it sends the address as LBA (`E0h | drive`, `082Ah`).
  - Function 08h is still capped at 1024 cylinders, and there are no INT 13h extensions (8 GB).
- With this BIOS, the firmware's cache is invisible to the PC: the card just looks like an IDE controller.

**Firmware (4.6)**
- **It's the same firmware family as the DC4030VL-2:**
  - the same board type byte (`43h`)
  - the same I/O ports, including `52h`–`58h`
  - the same LBA code

  So the EIDE4030Plus is built on the DC4030VL-2's design: the same main chip, and probably a revised board.
- **What changed from 4.50** (932 bytes):
  - Almost everything is in the reset and start-up code (`7C00h`–`7FFFh`). At reset, 4.6 reads port `02h` and later tests bit 6 of it. That's probably a jumper or board-revision bit, so one firmware can set up both boards.
  - Outside that: the version byte (`42h`: 05h → 06h), the first two bytes (the checksum fix), and two jump targets into the moved start-up code (`2E77h`, `2E7Eh`).
- The addressing is the same as 4.50: LBA (28-bit) and CHS.
- **Bad cache memory crashes 4.6 at power-on.** 4.50 blinks the LED 8 times instead. Our LBA build repairs it.

**Hardware:** the IDE connector's DMA pins (21 DMARQ, 29 DMACK) don't seem to be connected to anything (checked by Douglar), so the drive side is PIO only. MWDMA2 and UDMA33 aren't possible without rewiring the card.

## Promise DC420

- **CPU:** The Retro Web says Harris CS80C286-20, but the chip in its photo has an Intel logo. The part number isn't readable.
- **ROM set:** `dc420roms`: `DC420 Firmware E.BIN` (even) and `DC420 Firmware O.BIN` (odd). The original names were `420 Firmware.BIN` and `420 bios.BIN`; both files are firmware. Each 32 KB file has its code in the top 16 KB.
- **Firmware 1.3** already has the LBA code. It's the same design as the DC4030VL-2's 4.50, with tables for two drives and most variables at other addresses.
- **Patched firmware:** `Build\DC420`, LBA up to 128 GB. The original's cache only handles the first 8 GB.
- There's no host BIOS and no socket for one, so LBA depends on the motherboard BIOS, or on the new BIOS in another card's ROM socket, such as a network card's. IDENTIFY passes through, so an LBA drive shows as LBA-capable.
- **A different board design from the DC4030VL boards:**
  - its own reset code (ports `00h`, `04h`, `08h`, `16h`, `1Ah`)
  - no port `50h`, so no EEPROM for settings
  - none of the DC4030VL-2's `52h`–`58h` registers

  So its firmware can't be swapped with any DC4030VL board's.
- **To test:** an LBA drive on a motherboard BIOS with LBA. First with the cache on, then with the cache off, using a file stored above 256 MB.

## Tekram DC-600B

- **16-bit ISA card** with floppy, an 80188 and up to 16 MB of cache.
- **Also sold as the Datacare DI-410.** The card in the photo carries both names.
- **Also sold as the Longshine LCS-6641.** The photos show the same board layout. Its IDE chip is marked TRM168 instead of ST100AII, and the Tekram and BusLogic ROMs list the LCS-6641 by name. The Retro Web has a 2.00 driver disk for it, for DOS, Windows 3.1, OS/2 and NetWare.
- **ROM:** 1.2D, dated Sept 22 1992, in `Origonal\tekram-dc-600b`: U9 is the BIOS, U19 the firmware and setup.

## Tekram DC-600T

- **16-bit ISA card** with the same CPU and IDE chip as the DC-600B, on a different board.
- **The Tekram DC-600 is the same card** (Douglar found no differences), so it has no row of its own.
- **ROM:** 1.30, dated Feb 19 1993, in `Origonal\tekram-dc-600t`: U14 is the BIOS, U19 the firmware. 97% the same code as the DC-600B's.

## Tekram DC-600C

- **16-bit ISA card**, IDE only, with up to 16 MB of cache.
- **Also sold as the Tekram GreenCache Raid** (Douglar).
- **ROM:** 2.02, dated Dec 30 1993, in `Origonal\tekram-dc-600c`: one 64 KB chip, 95% the same code as the DC-600CF's.

## Tekram DC-600CF

- **16-bit ISA card**, with a Harris 80C286-20 and a Tekram TRM600C or BusLogic BA65C10 IDE chip.
- **Newest ROM:** V2.09, in `Origonal\tekram-dc-600cf`. Its `READ.ME` says it's for the DC-600CF and DC-600CD.
- **Older ROM:** `BusLogic BT-510A`: `DC600CF.FRM`, one 64 KB EPROM (27512 at U2). It's Tekram's V2.06 for the DC-600CF and DC-600CD, dated Aug 16 1995, and prints Tekram's name. The Retro Web also lists it for the BT-510A.
- V2.06's byte sum is 5A00h, which matches the checksum in its `READ.ME`, so the dump is good.
- **Also sold as the BusLogic BT-510A,** with the BA65C10. The Retro Web also has V2.01 and V2.04 for the BT-510A.
- **128 GB ROM:** built. See "LBA28 ROMs for the 2.0x cards".

## Tekram DC-600HC

- **16-bit ISA card**, IDE only, with the same CPU and IDE chip as the DC-600C. The Retro Web has no ROMs for it.
- **Those chips are doubtful:** the BusLogic and Tekram ROMs group the DC-600HC with the older 80188 cards ("DC-600T/B/HC"), and The Retro Web has no photo.
- **HC is not a new model:** Tekram used it for minor board revisions or OEM and bulk runs, and left it out of the main retail manual (Douglar). With the ROMs' grouping, that makes it most likely a DC-600B or DC-600T run, with an 80188 and an ST100AII.

## Tekram DC-600CD

- **16-bit ISA card: a DC-600CF with one more IDE port** (from Douglar). The extra port is plain ISA IDE and works with ATAPI devices, such as CD-ROM drives. The other two are the cached ports for hard drives.
- **The Retro Web's photo of the BusLogic version agrees:** the board is marked "BT-510A ASSY 1002323B" and has the BT-510A's CPU and IDE chip. It also has a 32 MHz oscillator.
- **Also sold as the BusLogic BT-510CD.** The Retro Web's drawing of the DC-600CD has the same layout, with three IDE connectors. There's no photo to check the chips.
- **ROM:** V2.09, the DC-600CF's file, and before it V2.06, in `BusLogic BT-510A`. Both `READ.ME` files name the DC-600CF and DC-600CD. The BT-510CD in the photo has 2.05 ("5002185-2.05"), which we don't have here.

## Tekram DC-620B

- **32-bit EISA card** with floppy, an 80188 and up to 16 MB of cache.
- **It's the EISA version of the DC-600B,** with an ST200AEI as the IDE chip.
- **Also sold as the Datacare 9234** (Douglar).
- **The card in the photo was sold by Datacare:** both ROM labels say "1991 DataCare International". The card itself shows no model number.
- **ROM:** two chips. The Retro Web has no copy of them.
- **The only EISA caching IDE card found on The Retro Web.** The DTC2190 is EISA with four IDE drives, but nothing there says it has a cache.

## Tekram DC-680T

- **32-bit VLB card, also sold as the DTC DTC2277 and the Longshine LCS-6941.** The photos show the same board under all three names.
- **The Tekram DC-680 is the same card** (Douglar found no differences), so it has no row of its own. The Retro Web puts both on one page, with the same chips and photos of the same board. Tekram's 1.40 and 1.50 ROMs still list the DC-680, DC-680B and DC-680T by name.
- **The Retro Web lists the DTC card twice,** as "Tekram Ver. 1" and "Tekram Ver. 2". Both are this card. The Ver. 2 drawing and the DC-680 drawing have a jumper, JP4, that the Ver. 1 drawing lacks.
- **Not every LCS-6941 is this card.** Longshine's V4.4 BIOS under the same name is for the Promise DC4030VL-2.
- **The DTC card's own label says "2277VL"**, though The Retro Web lists it as the DTC2277.
- **CPU:** the DTC and Tekram cards in the photos have a 16 MHz 80186, and the Longshine a 12 MHz one.
- **ROMs:** `Origonal\tekram-dc-680t-2.02`, `tekram-dc-680t-1.50` and `dtc2277-tekram-ver-1` (1.40, from the DTC), all from The Retro Web.
  - 2.02 leaves the U20 socket empty, and 1.50 fills all three.
  - 2.02 is new-generation code, 1.50 and 1.40 are old-generation (see "How alike the ROMs are").
  - The DTC card in the photo has U20 empty and two chips labeled "VIC02B-E" and "VIC02B-O", so it probably runs 2.02.

## Tekram DC-680C

- **32-bit VLB card**, with the same CPU and IDE chip as the DC-680CD, and up to 16 MB of cache.
- **Also sold as the BusLogic BT-410A,** with a BA69C10 as the IDE chip. Tekram's version has a TRM680C (Douglar). The Retro Web has V2.09 and V2.04 ROMs for Tekram's. We don't have them here.
- **ROM:** V2.05, BusLogic's version, the file in `buslogic-bt-410cd`, which The Retro Web lists for both BusLogic cards. See the DC-680CD for what's in it. The site also has V2.01, the BT-410A's own.
- **4 GB limit:** the site says the BT-410A seems to have one, and that 8 GB disks may be detected without "track remap" working.

## Tekram DC-680CD

- **32-bit VLB card**, with a Harris 80C286-20 as its own CPU and a Tekram TRM680C (Douglar) or BusLogic BA69C10 IDE chip.
- **It's a DC-680C with one more IDE port,** as the DC-600CD is to the DC-600CF. The Retro Web lists three IDE connectors. The extra one is probably for ATAPI devices too.
- **Also sold as the BusLogic BT-410CD,** with the BA69C10. The photos show the same board. The Retro Web has V2.06 for the DC-680CD, newer than the V2.05 here, and gives a second name, Precision Instruments CARDVLB-C.
- **ROM set:** `buslogic-bt-410cd`: `Buslogic BT-410a BIOS v2.05.BIN`, one 64 KB EPROM dated Jan 17 1995. The file is named for the BT-410A; The Retro Web lists 2.05 for the BT-410CD too.
- **The ROM is BusLogic's version of Tekram's** (see "BusLogic and Tekram twins"). It carries Tekram's 1993 copyright, and about 84% of it matches the DC-600CF's.
- One EPROM holds the BIOS, the setup utility and the card's own firmware, so they share a version number.
- **BIOS:** "track remapping" gets past 528 MB per disk under DOS.
- **Firmware:** CHS only. It always builds drive/head as `A0h` or `B0h`, and it never reads the LBA fields from the drive's IDENTIFY data.
- The Retro Web notes a likely 4 GB limit for the BT-410A (DC-680C).
- **128 GB ROM:** built, for the BA69C10. See "LBA28 ROMs for the 2.0x cards".

## Datacare 074012A

- **16-bit ISA card** with floppy, an 80188 and up to 2 MB of cache. The Retro Web has no ROMs.
- **No IDE chip:** the photo shows only plain logic chips and labeled PALs. It has a 24 MHz oscillator.
- **ROMs:** two chips. One is labeled "1991 DataCare International".
- It isn't a DC-600B: that card has the same CPU, but its ST100AII chip does the job of all that logic.

## UltraStor Ultra 15C

- **16-bit ISA card**, also called the U15C, with one IDE connector and up to 8 MB of cache. Its chips are UltraStor's own.
- **ROM:** none on The Retro Web, and it lists no CPU.

## Waiting for more information

From Total Hardware 99 ([copy](https://th99.classic-computing.de/)), which doesn't give the CPU, chips or ROM versions. Douglar supplied the names.

| Card | Drives | Notes |
|---|---|---|
| [Alpha Research S455I](https://th99.classic-computing.de/c/A-B/20310.htm) | 4 IDE, 2 floppy | EISA, half length. Two drives on one connector show up as one large drive |
| [Perceptive EasyCache Pro](https://th99.classic-computing.de/c/P-R/20156.htm) | 4 IDE, 2 floppy | Serial port. Also an EasyCache IDE without "Pro", and ESDI and SCSI versions |
| [Perceptive WinStor, QuickCache](https://th99.classic-computing.de/c/P-R/20161.htm) | 4 IDE, 2 or 4 floppy | The WinStor has 512 KB on the board and a socket for a compression module |
