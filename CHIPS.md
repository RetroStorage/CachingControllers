# The chips on the caching cards

What each chip does and which registers it has, worked out from the cards' own firmware, their BIOSes and our emulators.
We found no datasheets for the card-side chips (searched 2026-12-23). The PDC20230C's registers are described in XTIDE Universal BIOS
([PDC20x30.inc](https://www.xtideuniversalbios.org/svn/xtideuniversalbios/trunk/XTIDE_Universal_BIOS/Inc/Controllers/PDC20x30.inc)). This page covers the software side only: pinouts and exact timing need a datasheet or a
logic analyzer.

**How sure:** **K** = the firmware shows it directly. **I** = follows from how the firmware uses it, and the emulated card works that way.
**G** = a guess. Where nothing is marked, it's K. No register here has been checked on a real card.

## Who does what

All these cards work alike. A small x86 CPU runs the firmware and decides, and the chips move the data:

1. The **PC side** looks like an IDE drive to the PC: the registers at 1F0h-1F7h and 3F6h, busy and ready, and the interrupt.
2. The **drive side** has real IDE cables. The CPU writes commands to the drive's registers through the chip.
3. A **transfer engine** moves whole sectors between the cache memory and either side. The CPU gives it an address and a start.

So **the CPU never sees a data word go by**, and the drive's cycle time isn't in the code. It comes from the chip, and from any timing bits
the firmware sets.

| Chip | Cards | Part of the job |
|---|---|---|
| Promise PDC20030A | DC99, DC100, DC2031, probably DC2030 and DC2032 | Cache chip of the 80186 cards. No firmware seen, so nothing is known |
| Promise PDC20130A | DC200, DC420, all three DC4030VLs, EIDE4030Plus | Cache memory, both engines, PC registers, drive registers (I) |
| Promise PDC20230B, PDC20230C | B: DC4030VL-1. C: DC420, DC4030VL-2, EIDE4030Plus | VL-bus side. The C has a speed register |
| PAL logic | DC200, DC4030VL | Bus side, without a chip |
| Promise PDC20330A | DC4030VL-2, EIDE4030Plus | Probably ports 52h-58h: ROM address, IRQ (I) |
| ST100AII, TRM168 | Tekram DC-600B, DC-600T | Everything, first generation, ISA |
| ST200AEI | Tekram DC-620B | The same for EISA. No firmware seen |
| ST300ALI | Tekram DC-680T | Everything, first generation, VLB |
| Tekram TRM600C, BusLogic BA65C10 | DC-600C, DC-600CF, DC-600CD | Everything, second generation, ISA |
| Tekram TRM680C, BusLogic BA69C10 | DC-680C, DC-680CD | Everything, second generation, VLB |
| ATronics IDEC-2020L | VL-CACHE, VL-CACHE+ | Everything, VLB. Runs a version of Tekram's first-generation firmware |

## How fast is the drive side?

**Not measured on any card.** What the code shows:

| Card | Drive timing in the firmware |
|---|---|
| Promise, all | None that we recognise. Four start-up values are unexplained (see "Start-up table") |
| DC-680T (1.50 and 2.02), DTC2277 1.40 | **Measures the bus clock at start-up** with one timed transfer, then sets two timing bits for the drives |
| VL-CACHE (DTC2177) 4.21 | None that we recognise. The bus clock isn't measured |
| DC-600B, DC-600T | Fixed: both timing bits for some transfers, only 02h for others |
| DC-600C, DC-600CF, DC-600CD, DC-680C, DC-680CD | Fixed. 2.02 leaves a timing bit off that 2.05, 2.06 and 2.09 have on |

- **The DC-680T gives the only number.** Its five limits fit a transfer of 32 bus clocks per word: 640 ns at 50 MHz, 800 at 40, 960 at 33
  (I: assumes a 12.5 MHz card CPU, from its 25 MHz oscillator). It's timed with the setting used for 50 MHz. PIO mode 0 is 600 ns, about 3.3 MB/s. If
  the drives run at the same rate, that's all they get.
- **No firmware tells the drive to use a faster mode.** None sends SET FEATURES (`EFh`), and the Promise ones refuse it from the PC.
- **The "PIO timing" line in the Tekram setup isn't a setting.** It shows what the drive says it can do, as mode 0-3, or up to 5 in 2.06 and
  2.09. "Disk transfer rate" in the first generation is the same: decoded from the drive's data, not measured.
- **The EIDE4030Plus's BIOS 3.3 does send `EFh`** for PIO mode 3 or 4 (3069h). Its firmware refuses the command, so this has no effect on drives behind the
  cache. The code is probably there for Promise's plain VL-bus cards, which use the same BIOS.
- **All of it is PIO.** The EIDE4030Plus's DMA pins don't seem to be connected.

**To measure it:** our BIOS V0.5 has a "Measure Transfer Rates" page (`BIOS\README.md`). A real card with a fast drive or a CompactFlash
card will show what the drive side can do.

## Promise PDC20130A and friends

I/O ports as the card's CPU sees them. `86Box\DESIGN.md` has the details, the interrupt sources and the vendor commands.

| Port | What | |
|---|---|---|
| 00h | LED | K |
| 02h r | Bits 6-7 board straps, 8-11 PC-side FIFO not empty, 13 interrupts blocked, 14 none in service | I |
| 04h | Cache memory size | I |
| 06h | Drive engine: bit 5 direction (1 = from the drive), bit 4 rising = move one sector, 40h = stop | K |
| 08h | Bank in the CPU's 256 KB window at 40000h | K |
| 0Ah r | Low byte: words still to move on the PC side. High byte: drive engine busy | I |
| 0Ch | Write blocks interrupts, read allows them | K |
| 0Eh w | End of interrupt | K |
| 10h | Written once: 11h or 15h, see below | G |
| 14h r | What happened, 9 bits; reading clears it | K |
| 16h | Interrupt mask, same bits | I |
| 18h | PC engine: 0 stop, 8 to the PC, 4 from the PC | K |
| 1Ah | Status for the PC: bit 7 busy, 5 corrected, 4 interrupt, 0 error | K |
| 1Ch | The drives' ready, fault and seek bits | K |
| 20h-2Eh | The PC's registers 1F1h (error) to 1F7h | K |
| 30h | Drive engine's address, in 256-byte units | K |
| 38h, 3Ah | PC engine's address, and the next buffer in the chain | K |
| 3Eh, 76h r | Where the PC engine is in the chain | I |
| 40h-4Eh | The drive's registers 1F0h-1F7h | K |
| 50h | Settings EEPROM. On the DC200, DC4030VL and DC4030VL-1 also the ROM address | K |
| 52h, 54h | ROM address, IRQ: DC4030VL-2 and EIDE4030Plus only | K |
| 56h, 58h | Turbo and interleave bits; 3 at reset. The same two cards | G |
| 6Ch | The drive's 3F6h: 4 = reset | K |
| 70h | Which cable | K |
| 72h, 78h, 7Ah, 7Ch, 7Eh | Written once, never read | G |

**Start-up table.** Each firmware writes these once, and nothing else touches the unknown ones:

| Port | 06h | 0Eh | 10h | 16h | 1Ch | 20h-2Eh | 70h | 72h | 78h | 7Ah | 7Ch | 7Eh |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Value | 40h | 0 | **11h or 15h** | 1FFh | 0 | 0 | 0 | E0h | 1 | 1 | FFh | FFh |

- **Port 10h is the only one that differs:** 11h in the DC200 (1.60, 1.80), DC4030VL 1.2, DC4030VL-1 2.3 and DC420 1.3, and 15h in 4.50
  (DC4030VL-2) and 4.6 (EIDE4030Plus). The cards with 15h also have the 28 and 32 MHz oscillators, so bit 2 may have to do with the clock or a timing (G).
- **If any port sets the drive's timing, it's most likely 10h, 72h, 78h or 7Ah** (G). Only a real card can show it: change one bit, then
  measure.

**On the PC's side** (PDC20230): three reads of 1F2h in a row turn on 32-bit data. On the C, a longer sequence opens a speed register, which the
BIOS sets for a bus under 50 MHz or at 50 MHz and faster. That's the PC's side of the card, not the drive's.

## Tekram and BusLogic, second generation

TRM600C = BA65C10 (ISA) and most likely TRM680C = BA69C10 (VLB). Registers are in the CPU's memory. The firmware also runs on the ST300ALI
(2.02), so the last two columns do the same job.

| What | ISA | VLB | ST300ALI |
|---|---|---|---|
| PC side: ROM address (bits 1-3), floppy off (4), 170h instead of 1F0h (5) | FC80h | FC80h | F780h |
| Memory map: bit 4 = memory instead of ROM in the second 64 KB | FC81h | FC81h | - |
| Page (512 bytes) in cache memory; writing it starts the engine | FC90h | FC90h | F784h, F786h; start F783h |
| First word in the sector | FCA0h | FCA0h | F788h |
| Bit 3 engine done, bit 0 EEPROM data | FCA1h | FCA1h | F7A2h |
| **Engine: from where to where** | **FCB0h** | **FCC1h** | **F78Ch** |
| Drive interrupts: bit 3 cable 0, bit 2 cable 1 | FCB1h | FCF1h | F7A4h |
| Status for the PC: bit 0 interrupt, 1 error, 4 finished | FCC0h | FCC0h | F78Ah |
| Settings EEPROM: bit 7 select, 6 clock, 2 data | FCC1h | FCD1h | F78Ah |
| PC's registers 1F1h-1F7h | FCD2h-FCDEh | FCD2h-FCDEh | F7C2h-F7CEh |
| Free-running counter | FCE0h | FCE0h | - |
| Sleep until an interrupt | FCF0h | FCF0h | - |
| Drive registers, cable 0 and 1 (every second byte, +2Ch or +1Ch = 3F6h) | FD00h, FD40h | FD00h, FD40h | FF80h, FFA0h |
| Window on the sector | FE00h | FE00h | FFF0h |

**The engine register's values:**

| Value | Moves |
|---|---|
| 3Eh / 7Eh (ST300ALI: BEh / FEh) | CPU writes / reads the sector |
| DEh / 9Eh | to / from the PC |
| 88h / 84h, plus timing bits | from the drive on cable 0 / 1 |
| C8h / C4h, plus timing bits | to the drive on cable 0 / 1 |
| 3Fh (ST300ALI: 3Eh) | off |

**Timing bits, 20h and 02h** (I):

| Firmware | Bits |
|---|---|
| DC-680T 2.02, bus at 50 or 40 MHz | 20h |
| DC-680T 2.02, 33 MHz | 22h |
| DC-680T 2.02, 25 or 20 MHz | 02h |
| DC-600C 2.02 | 02h |
| DC-600CF 2.09, BT-510A 2.06, BT-410A 2.05 | 22h |

The faster the bus, the slower the setting has to be, so on the ST300ALI 02h is the fast setting and 20h the slow one. Whether that also holds
for the TRM600C isn't known.

## Tekram, first generation

ST100AII (ISA: 1.2D, 1.30) and ST300ALI with its older program (1.40, 1.50). The ST300ALI is the same chip as above. The 1.x program just sees
it at another address.

| What | ST100AII | ST300ALI |
|---|---|---|
| PC side: ROM and port addresses | C000h | C000h |
| Page | C002h as a word: also starts the engine | C004h, C006h; start C003h |
| Status for the PC, and the EEPROM's lines | C005h | C00Ah |
| Engine: from where to where | C006h | C00Ch |
| LED (bit 2 low = on) | C007h | C00Eh |
| Bit 3 engine done, bit 0 EEPROM data | C021h | C022h |
| Drive interrupts; on the ST100AII also jumpers | C022h | C024h |
| PC's registers 1F1h-1F7h | C041h-C047h | C042h-C04Eh |
| Drive registers, cable 1 and 2 | D000h, D020h | D000h, D020h |
| Window on the sector | D070h, 8 bits | D070h, 16 bits |

## ATronics IDEC-2020L

From the VL-CACHE's (DTC2177) firmware 4.21, complete since 2026-12-23. The chip does the same job as the ST300ALI, with other registers.
Drive and PC registers are one byte apart, as on the IDE bus itself.

| Address | What | |
|---|---|---|
| C000h | Page (512 bytes) in cache memory, a word; writing it starts the engine | K |
| C002h | Layout, set before each page: 80h = 32-bit, 0 = 16-bit | I |
| C003h | Status for the PC: bit 0 interrupt, 1 error, 4 finished. The EEPROM's lines: 7 select, 6 clock, 2 data | K |
| C004h | Engine: from where to where, see below. Bit 0 also toggles in the error blinking | K |
| C005h | ROM address and ports, from the jumpers | K |
| C006h | Bit 3: 32-bit data for the PC. Bits 0-1: set for a 33 MHz bus ("Optimized for" in the setup) | I |
| C007h, C008h, C009h | Written at start-up: 0, 40h then 0Ah, 15h. Bit 6 of C008h is also pulsed after the CPU has used the cache memory | G |
| D000h-D007h, D086h | Drive registers and 3F6h, bus 1. Bus 2: D100h-D107h, D186h | K |
| D200h-D207h | The PC's registers 1F0h-1F7h | K |
| D280h | The cache memory for the CPU, 8 bits; moves on by itself | K |
| D300h | Written while the CPU copies; perhaps a refresh | G |
| E000h r | Bit 3 engine done, bit 0 EEPROM data, bit 2 perhaps memory parity | K, parity G |
| F000h r | Bit 3 interrupt from bus 1, bit 2 from bus 2; the rest are jumpers | K |

| C004h | Moves |
|---|---|
| BEh / FEh | CPU writes / reads the sector |
| 9Ch | from the PC |
| DCh / DDh | to the PC / the last sector |
| A8h / A4h | from the drive on bus 1 / 2 |
| E8h / E4h | to the drive on bus 1 / 2 |

- **The cache memory is laid out for 32-bit data.** The commands B2h (read) and B3h (write) use it as it is. For the normal commands (20h,
  21h, 30h, 31h) the CPU has to rearrange each sector, about 2.5 KB of single-byte copying. At 12 MHz that's an estimated 5 to 6 ms a sector, or about 100 KB/s.
- **If anything sets the drives' timing, it's C007h, C008h or C009h** (G).
- **It looks closest to the ST100AII, the ISA chip** (G): both have the drive and PC registers one byte apart, and in both, writing the page register starts the engine. The
  ST300ALI has its registers two apart and separate start registers. That fits a branch off the ISA hardware, with early Tekram firmware. Nothing we have proves which came first.

**One surprise in the Tekram firmware:** the DC-680T's 1.50, the DTC2277's 1.40, the VL-CACHE's 4.21 and every 2.0x version have a routine that shortens a read of 32 or more
sectors when the PC asks for it from the start of a drive for the sixth or seventh time in a row. The PC gets 4/7 (1.x) or 3/5 (2.0x) of the data and
no error. The card's own INT 13h accepts that, so a disk benchmark shows a rate up to 1.75 times too high. We can't see another use for it. **Don't trust an
old benchmark result from these cards.** The 1.x versions do it only when the card's INT 13h is in use. The 2.0x versions don't check that. Our patched
Tekram ROMs of 2026-12-23 and our VL-CACHE firmware 4.30 no longer do it.

## What a real card could settle

1. **The drive's cycle time:** a logic analyzer or a scope on the IDE cable's DIOR- (pin 25) during a read. This is the best single test.
2. **Without one:** the transfer rates from our BIOS, with a fast drive, first as it is and then with one start-up value changed.
3. **The CPU's clock,** on its clock pin.
4. **Clear photos of the chips' markings,** and of which chip the IDE cable's data pins go to.
