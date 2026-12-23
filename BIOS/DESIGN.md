# Host BIOS design

**One ROM for every card.** All six cards answer the same Promise command (`F0h`), and `F0h/10h` returns a
512-byte settings block that starts with the board type. The BIOS picks the card's name and menu items from
a table (`cards:` in `pcbios.asm`):

| Type | Card | Menu items |
|---|---|---|
| 20h | DC200 | mode, handler, ROM address, drives |
| 40h / 41h | DC4030VL / VL-1 | the same, and data transfers |
| 43h | DC4030VL-2, EIDE4030Plus | also IRQ and bus speed |
| 45h | DC420 | mode, handler, data transfers, drives; nothing can be saved |

**Reading and writing** use Promise's `F2h` and `F3h`, which take a sector number.
- The original firmware crashes on a count of 0 (256 sectors), so larger requests are split. The limit is 255.
- Reading 1F2h three times in a row switches the card to 32-bit data, so other code must never do that.
- 32-bit data is tested at start-up: the settings block is read 16-bit and then 32-bit, one right after the other, and the
  two are compared. Then the PC's memory bus is timed as V2.2 does (`bus16`). It's never tried on the DC200 (ISA).
  "Data Transfers: 16-bit Only" in the setup skips 32-bit even when both pass.
- Status bit 0 is the only error flag. Bit 5 can stay set after any refused command.
- After an answer appears in 1F3h, wait until the card isn't busy before reading 1F2h, 1F4h or 1F5h.

**The run-time table** (96 bytes) is in the RAM at the end of the card's ROM window (3F80h) if that RAM works,
otherwise in 1 KB of base memory. In Turbo it sits with the code in RAM. INT 13h points at a far call in the
table, so the code finds its table without a fixed address.

**Transfer rates (F3):** `rate` calls the INT 13h code itself (`xfer`) with the table in the work area, so it measures what DOS gets, polling
and 32-bit transfers included. It counts sectors over 36 clock ticks (2 seconds).

**Settings memory:** the layout is V4.44's. Two words V4.44 doesn't use (40 and 41) hold our settings: word 40 is the
mark `BL` (4C42h), word 41 has the per-drive LBA setting in bits 0, 2, 4 and 6, and "16-bit Only" in bit 8. They aren't in the checksum.
The card always puts the ROM address in use now into the block's first word. After a new address is saved, the
checksum is therefore off by the difference until a hardware reset. The BIOS allows for that.

**ROM address codes** (bits 8-10 of the first settings word): 2 to 7 mean C8000h to DC000h in order, except on the DC4030VL,
which has the three bits reversed: C8000h 2, CC000h 6, D0000h 1, D4000h 5, D8000h 3, DC000h 7. Its firmware
turns 0 and 4 into 7. `acode` in `pcbios.asm` converts them.

**Patched firmware** has `L` in byte 1 of the block. Without it, the BIOS limits drives to 8 GB.

**Test program:** `test\I13TEST.COM d[w]` checks INT 13h directly: random sizes, addresses and buffer offsets,
with extra traffic at 128 MB, 8 GB and the end of the disk. **With `w`, it overwrites the whole drive.**
