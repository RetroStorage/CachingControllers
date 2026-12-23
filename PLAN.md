# Plan: 128 GB LBA firmware and BIOS for the Promise caching cards

Goal, per card: a new firmware (a pair of 16 KB EPROMs) and, where the card has a BIOS socket, a new 16 KB BIOS. Together they should reach LBA drives up to 128 GB (the 28-bit LBA limit: 268,435,455 sectors), plus any speed-ups the hardware allows.

Written 2026-12-20, from disassembly only. Since then the firmware (`Build`) and the BIOS (`BIOS`) have been built, and pass in the emulated card. Most of the speed-ups are still open.

## What the research found

### Size: everything fits

| ROM | Used now | Room |
|---|---|---|
| Firmware (all five) | 32 KB = two 16 KB chips | 10.7–13.3 KB of zero runs inside the image |
| BIOS V1.2 | 12 KB | 4 KB to fill a 16 KB chip |
| BIOS V2.2, V4.4, V4.44 | 14 KB | 2 KB |
| BIOS V3.3 (EIDE4030Plus) | 16 KB | 5.9 KB of padding inside |

### 128 GB needs a wider cache tag in every firmware (the hard part)

The firmware stores each cache buffer's address as a tag:
- `+0Ah`: the low 16 bits of the block number
- `+0Ch`: bits 16–23 of the block number
- `+0Dh`: the drive number

In LBA mode, bits 24–27 (the low nibble of drive/head) are sent to the drive, but they **aren't in the tag**. So the cache handles only 2^24 sectors per drive: **8 GB**. Above that, sectors 8 GB apart share a cache entry, which **corrupts data**. Every firmware that has LBA today (4.50, 4.6, 1.3) has this limit.

**The fix:** keep bits 24–27 in the high nibble of the tag's drive byte. In R4.50 the tag is used about 81 times, and the drive byte also serves as a table index. So every place that reads the drive byte needs the drive masked out (`and 3`). There are three code families to patch:
- 1.2 / 2.3
- 4.50 / 4.6
- 1.3

This is the bulk of the work, and the riskiest.

### The BIOS needs INT 13h extensions

No Promise BIOS has extensions (functions 41h–48h), so INT 13h stops at 8 GB. Our own `VLBPIO\bios\i13\i13.asm` already has what's needed:
- translation (NORMAL / LARGE / LBA-assisted)
- extensions 41h–48h
- the 28-bit task file

It's 386 code, which is fine on VLB machines.

**Plan:** keep each Promise BIOS's own setup, cache memory test and EEPROM handling, and replace its INT 13h disk code with an i13-based handler. The handler talks to the card through the standard IDE registers at `1F0h`–`1F7h`, using READ SECTORS / WRITE SECTORS with the LBA bit set. The firmware already accepts that (the `test bl,40h` path). For V3.3 (EIDE4030Plus), the same applies to its INT 13h.

### MWDMA2 / UDMA33: probably not possible

- **UDMA33** needs the IDE interface to do source-synchronous strobes and CRC in hardware. The 1992–95 gate arrays on these cards can't, and firmware can't add it.
- **MWDMA2** needs the gate array to drive DMACK and answer DMARQ on the drive cable. No firmware has any trace of DMA:
  - it never sends READ DMA (`C8h`), WRITE DMA (`CAh`) or SET FEATURES (`EFh`)
  - drive data moves through the gate array's own transfer engine (ports `18h`/`38h`), in PIO

  **EIDE4030Plus: checked by Douglar (2026-12-20).** Pin 21 (DMARQ) and pin 29 (DMACK) of the IDE connector don't seem to be connected to anything, so DMA isn't possible on that card without rewiring it. The other cards haven't been checked.
- The CPU is an x86 (an 80286 running 186-class instructions), but the firmware doesn't use any 80186 on-chip DMA or timers.

### Speed-ups that are possible

1. **READ / WRITE MULTIPLE to the drive.** The firmware sends single-sector READ SECTORS / WRITE SECTORS (`20h`/`30h`) and never SET MULTIPLE (`C6h`). Multiple mode cuts one drive interrupt per sector to one per block. Whether it works depends on whether the transfer engine can take several sectors per DRQ. That needs a hardware test.
2. **Faster drive-side PIO timing.** On the DC4030VL-2 / EIDE4030Plus, ports `52h`–`56h` are set from the "less than 50 MHz / 50 MHz or faster" option. (2026-12-23: they aren't. They're the ROM address, IRQ and turbo bits. The candidates are ports `10h`, `72h`, `78h` and `7Ah`, see CHIPS.md.) If they're the drive-side timing, a faster setting for PIO 3/4 drives helps. That needs mapping.
3. **Add read-ahead: done 2026-12-23** in all six firmwares (item 12 in FW46_CHANGES.md). The original firmware has none: it reads only the sectors asked for. Tekram's reads on to the next 32-sector boundary after three or four reads in a row.
4. **Keep blocks that are read often: done 2026-12-22** in all six firmwares (item 10 in FW46_CHANGES.md).

## Build plan

**Phase 1: LBA to 8 GB on every card (low risk)**
- **Firmware 1.2 and 2.3 (DC4030VL, DC4030VL-1):** port 4.50's LBA branch. 4.50, 4.6 and 1.3 are unchanged.
- **Every BIOS:** i13-based INT 13h with extensions, capped at 2^24 sectors (8 GB) to match the firmware cache.
- Version stamps: firmware 4.50 and BIOS V4.44, as planned.

**Phase 2: 128 GB**
- Widen the cache tag in each firmware family.
- Lift the BIOS cap to 2^28 sectors.

**Phase 3: speed (after hardware checks)**
- MULTIPLE mode, drive-side timing, read-ahead.
- No DMA on the EIDE4030Plus: pins 21 and 29 aren't connected. On the other cards, only if those pins are wired.

**Tooling for all phases:**
- NASM patch files over the original images
- a Perl step that fixes the firmware word sum and BIOS byte sum, and splits the firmware into E/O 16 KB images
- a byte-compare against the originals, so only the intended bytes change

**Testing:** on real cards only (no emulator for these). Each step comes with a test checklist:
- a drive over 8 GB
- the cache in each mode
- a file write and compare above 8 GB and above 256 MB with the cache off
