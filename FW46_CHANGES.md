# Firmware 4.6 (EIDE4030Plus): what has to change for LBA to 128 GB

**Status (2026-12-20):** built as `Build/FW46/FW 4.6 LBA E/O (27C128).BIN`. It passes in
the emulated card (`86Box/test/pctest`) and isn't yet tested on hardware. The patch
source is `Build/FW46/fw46.asm`.

**Only use the current build** (MD5s in `Build\FW46\README.md`). Every build before 2026-12-21 can hang on a cached write across a multiple of 8 GB (item 4). A Windows driver also needs item 9, which the current build has. Item 11 only matters on a card with bad memory.

**Fourth build, 2026-12-20.** It adds items 4 to 7 below. Don't use the first three builds
(E chip MD5 0736889f..., 7976d79c... and 5afd60e8...). The first build still read the wrong sector with the cache
off (LBA above 256 MB, CHS above cylinder 2047), because of a second mask at 1750h that
the first audit missed.

The same patch is in `Build/DC200` for the DC200's firmware 1.80, in `Build/DC420` for the DC420's 1.3, and in `Build/DC4030VL-1` for
firmware 2.3, which had no LBA code of its own. `Build/DC4030VL` is the 2.3 build with the
DC4030VL's board set-up.

The full audit added a few more sites to the list below:
- the Promise F2h/F3h commands with the cache on (5283h, 573Dh) and the F2h
  early match in the interrupt path (50CAh, 5123h);
- two more band records (4F5Dh/4F6Eh, 58D1h/58E2h);
- the read-miss fetch at 566Bh. It was first listed as read-ahead, but the original firmware has none
  (measured 2026-12-22). Item 12 adds it.

The dirty-band bookkeeping keeps its old 16-bit key (drive<<8 | bits 16–23). Bands
8 GB apart share a counter, and the scan compares band keys rather than full tags.
That way none of its tables grow.

V4.44 already puts LBA bits 24–27 in the drive/head register for F2h/F3h; only the
firmware ignored them. So the Promise protocol now carries 28 bits end to end.

All addresses are offsets in the 32 KB code image (CS = F800h), so they are also
the addresses the card's CPU sees. Firmware 4.50 (DC4030VL-2) has the same code at
the same offsets below 7C00h (4.50 file offset = 4.6 offset + 18000h in the 128 KB
image), so this whole list applies to 4.50 as well.

## What already works

- **The host can already send LBA.** The read (2xh), write (3xh), verify (4xh) and
  seek (7xh) handlers test bit 6 of the drive/head register (12B2h, 1771h, 19A8h,
  5A77h, 5DEFh, 609Ah). When it is set they keep LBA bits 24–27 in the low nibble of
  the drive/head byte, set the card's own LBA flag (bit 2 of the drive byte, which
  becomes bit 6 when the command goes to the drive at 416Dh), and pass the full
  28-bit address through to the drive.
- **IDENTIFY reaches the host with one change:** 4D23h clears the low byte of word 47, so the PC sees no READ MULTIPLE (EC handler 5FDFh, the data moves through
  the transfer engine). The host sees the drive's own LBA bit (word 49) and its LBA
  size (words 60–61), so nothing has to be added there.
- **Commands the host can use:** 1x, 2x, 3x, 4x, 5x, 7x, 90h, 91h, 94h–99h,
  E0h–E3h, E5h, E6h, ECh, and the Promise vendor commands Fxh.
  Everything else gets ABORT (59B1h), including C4h/C5h/C6h (MULTIPLE), C8h/CAh
  (DMA) and EFh (SET FEATURES). Operating systems that try MULTIPLE handle the abort
  and fall back to single-sector commands.

## What is broken today, and has to change

### 1. Cache off: reads and writes above 256 MB (LBA) go to the wrong sector (bug in 4.6 and 4.50)

When the cache mode is 3 (off), the write handler at 5D03h does
`and word [si+4],07FFh` at **5D6Ch** before going to state 18h. On a CHS write
that only trims the cylinder to 11 bits. On an LBA write those two bytes hold LBA
bits 8–23, so bits 19–23 are thrown away and every write above 2^19 sectors
(256 MB) lands lower on the disk. Reads have the same mask at
**1750h**, in code that a disassembler skips because it follows a jump table. CHS
cylinders above 2047 (about 1 GB) are cut the same way. The cached path has no mask.
**Fix:** both masks are removed, for LBA and CHS.

### 2. Cache tag holds only 24 address bits (limit 8 GB per drive)

Each cache buffer's tag is 4 bytes at +0Ah..+0Dh: address bits 0–23 and a whole
byte for the drive. LBA bits 24–27 never get into it, so above 8 GB, sectors 8 GB
apart share one cache entry.

**New layout** (your suggestion: LBA28 in the low bits, drive in the top bits):

```
bits 31–28  drive (0–3; bit 31 and bit 30 always 0)
bits 27–0   LBA
```

The tag reads as one 32-bit number, drive first and then address, so:

- the existing paired compares (`cmp dx,[es:di+0Ch]` / `cmp cx,[es:di+0Ah]`) and
  the ordering checks (`ja`/`jc` after them) keep working unchanged;
- a carry out of bit 23 now runs into bits 24–27, where it belongs;
- `FFFF FFFF` (empty buffer) can't be a real tag, because the drive would be 15.

Changes this needs:

| What | Where | Change |
|---|---|---|
| Building the tag from a host command | LBA branch 12C0h, 5A7Ch, 609Fh; CHS branch 12F6h, 5AAEh–5ABAh, 60D1h–60DDh | DH = drive×16 + LBA bits 24–27 (LBA: from the drive/head byte; CHS: from the multiply's high byte), instead of DH = drive |
| Carry while walking a run | `adc dl,0` at 0611h, 1354h, 5321h, 53DCh, 5516h, 55A7h, 5C43h, 5CCFh | `adc dx,0`: a one-byte change (80h→83h), same length |
| Carry in the saved position | `adc byte [374h],0` at 5897h | `adc word [374h],0`: one byte (80h→83h) |
|  | `adc word [374h],0` at 20A9h, 4E20h, 4F03h, 5B6Dh | already right with the new layout |
| Drive read from a tag | `mov bl,[es:di+0Dh]` at 062Ah, 064Ah, 25A2h, 283Ch, 29D3h, 4674h, 473Fh, 49D2h, 6277h | add `shr bl,4` (through a short stub, 3 bytes don't fit in place) |
| Drive read from the saved position | `mov bl,[375h]` 2A79h, 4F5Dh, 58D1h; `mov al,[375h]` 2B0Eh; `mov bl,[1402h]` 566Bh; write `mov [375h],al` 598Eh | same shift (and ×16 on the write) |
| Per-region counters indexed by the high tag word | `mov bx,[es:di+0Ch]` + `shr bx,1` + `and bx,-2` at 0634h, 0656h, 0669h, 25ACh, 4749h, 49DCh | the index would run past the 512-byte table at A5FEh; rebuild it as (drive, address bits 17–23) so it stays in range |
| Others to check one by one | `mov ah/al/cl/ax,[es:di+0Ch]` at 2159h, 25C2h, 25D1h, 2737h, 274Dh, 282Bh, 29C2h, 47A9h, 578Eh, 57DBh, 6266h; `[374h]` readers 4868h, 48D2h, 496Fh, 4F4Ch, 4F6Eh, 58C0h, 58E2h, 5B52h | most only use address bits 16–23 (the hash) or copy the whole word; each one still gets checked |

The hash (bits 4–17 into the 16 K-entry table at 15B6h) doesn't need to change:
every hit is confirmed by the full 32-bit compare.

### 3. Commands the card makes by itself always use CHS

When the firmware writes delayed data back to the drive, fetches missing sectors, or runs the
Promise linear commands, it turns the sector number back into
cylinder/head/sector by dividing by heads×sectors and then sectors:

| Where | What it is |
|---|---|
| 1870h–1895h | Promise vendor read (linear address from the host in sector..head bytes) |
| 1B33h–1B58h | Promise vendor write |
| 4685h–46A8h | delayed write: write a dirty cache buffer back to the drive |
| 5679h–569Bh | read-miss fetch |

Above about 8.4 GB a CHS address isn't valid any more, and once the cylinder needs
more than 16 bits the `div` faults. **Fix:** replace each of these with one shared
routine. If the address fits in CHS (cylinder < 16384), it builds the same CHS
block as today, so nothing changes below 8.4 GB. Otherwise it builds an LBA block:
sector = bits 0–7, cylinder = bits 8–23, head = bits 24–27, and the LBA flag in the
drive byte. Every drive big enough to need this supports LBA, so the card doesn't
need to check IDENTIFY for it. 4685h also drops the drive (`and dx,0FFh`) and must
take bits 24–27 and the drive from the new tag instead.

### 4. A write across a 128 MB boundary can hang the card (Promise's bug, in every original tested)

Each drive is split into 128 MB bands of 2048 slots, 128 sectors per slot. After a write, the
firmware records the highest slot used (4F64h for 2xh/3xh, 58D8h for F3h), and the flush never
looks above it. It only records the *last* sector's slot. A write that crosses into the next
band ends at a low slot, so the blocks at the top of the old band are never found. The flush
then loops for good. An earlier write near the end of any band on that drive hides the bug.
**Fix:** when a write ends in slots 0-2, the highest slot is set to the last one (`topslot`).

**The same thing happened at every multiple of 8 GB, in our first builds** (found 2026-12-21 with the new
BIOS). The firmware also records each drive's highest band, but bands are numbered by address bits 18-23,
so the numbers start again every 8 GB. A cached write across such a boundary ended in band 0, the last
band was never recorded, and the card hung. **Fix:** a write that ends just above a multiple of 8 GB
records the last band (`band374`).

### 5. A read miss edits the cache lists with interrupts on (Promise's bug)

When the drive is idle, the read-miss code blocks interrupts and starts the drive. When the drive is
busy it skips the block, but still moves buffers between lists, and an interrupt can edit the same
lists at that moment. In the emulator the card then hung or returned wrong data, though rarely.
**Fix:** block first, in every case (56B3h). At the end (571Ah), unblock only if no event is waiting in
`[35Dh]` (`endmiss`). This code can run inside the event loop, which reads `[35Dh]` and acts on it a few
instructions later. An interrupt in between handles the same event twice, and the PC gets part of one
sector followed by the next one.

### 6. The flush can read past the end of its table (Promise's bug, made worse by item 4)

The table of dirty slots ends at slot 0FFEh. The next word is drive 0's heads × sectors value (A5B6h).
When an upward sweep finishes at slot 0FFEh, the downward sweep starts one entry too high and can take
that value (1008 = 03F0h) for a dirty buffer. The card then writes garbage to a wrong address. The
originals reach this only after a write that ends in the last slot of a band. Item 4 records that slot
on every crossing, so it needed this fix too.
**Fix:** the downward sweep starts at 0FFEh at most (0441h, `turn`).

### 7. A new read can match itself and return the previous command's data (Promise's bug)

If a read repeats the previous command, the card resends the same buffers (5A33h). It compares the new
command's record with the last one (`[350h]`). If a fast PC sends a command before the previous handler
has moved to a new record, both pointers name the same record, so the command always matches. The PC then
gets the previous command's first buffer.
**Fix:** when both pointers are the same, it isn't treated as a repeat (`repeat`).

Addresses in items 5 to 7 are for 4.6. The sources for 2.3 and 1.80 list their own.

### 8. A mark for the new BIOS

Byte 43h of the image, 0 in every original, is `L`. The card sends it as byte 1 of its settings block, so
the new BIOS can tell a patched card (128 GB) from an original one (8 GB) without a new version number.

### 9. "Wait for the interrupt" now can't be mistaken for an address

After `F2h` with the cache on, a hit gives data at once and a miss interrupts later. On a miss the firmware
writes a marker to 1F6h so the PC knows which it got. The originals write `01h`, but 1F6h also holds bits
24-27 of the sector number the PC sent, and bit 0 is set in every other 8 GB (8-16, 24-32 and so on). There, a hit
looks like a miss, and a driver waits for an interrupt that never comes. Our BIOS and V4.44 poll, so they
aren't affected, and Promise's Windows driver stops at 8.4 GB.
**Change:** the marker is `81h` (5260h, 5401h, 548Fh). A driver tests bit 7, which an `F2h` address never sets.
Bit 0 is still set, so Promise's driver works as before.

### 10. Data that is read again stays in the cache

New data takes the buffers at the head of the list of clean ones. The originals move a buffer to the tail when it is
written, or read together with sectors that weren't in the cache. A read that is fully in the cache leaves it in place. So a FAT or
directory sector drops out once one cache size of other data has gone by, however often it was read.
**Change:** a cached read sets bit 14 of the buffer's flags word (+0Eh, unused in the originals). When buffers are
taken from the list, a marked one loses the mark and goes to the tail instead. An `F3h` write takes buffers on its own path,
so that path does the same. The code is in `Build\touch.inc`, shared by all six firmwares.

- In the emulated card, data that is re-read stays cached in 9 of 9 cases on each firmware. In the originals it doesn't.
- Cached reads take the same time as before. Uncached 64-sector reads take about 1% longer.
- Moving the buffers right after the read, the obvious way, corrupts data: with a fast PC the interrupts nest and overflow the
  card's 250-byte stack.

### 11. A failed cache memory test crashes the card (Promise's bug, 4.6 only)

At power-on the card tests its cache memory (7EC1h-7FCAh). On an error, 4.50 jumps to `mov cx,8` / `jmp 1EE6h`, which blinks the LED
8 times, pauses and repeats. In 4.6 the test is 20 bytes longer, so those two instructions start at 7FEEh and the reset vector at 7FF0h covers all but
two bytes of them. The card runs into the leftovers and stops. The user sees a dead card and no code.
**Fix:** the jump at 7F1Ch goes to a copy of the two instructions in the free area (`ramerr`). 4.50, 2.3 and 1.80 have this code intact, and the DC420's 1.3 has
a different test with its own LED codes, so only the 4.6 build changes.

In the emulated card with one memory bit stuck at 1, at four addresses above the first 6 KB: the original 4.6 and our earlier build stop at 7FF5h
each time, and this build blinks 8 each time. A bad bit in the first 6 KB is caught by an earlier test, which blinks 4
and always worked.

### 12. Read-ahead

The originals read only the sectors the PC asks for. After three reads in a row that follow on from each other, the card now fetches the next
sectors by itself while it has nothing else to do. The code is in `Build\ahead.inc`, shared by all six firmwares.

- It reads 4 sectors at a time, up to 32 ahead of the PC, and carries on while the PC takes the data it asked for.
- It stops when the PC does something else, and when a write is waiting. It never takes buffers that were read again (item 10), and
  leaves at least 320 clean ones alone.
- After a drive error it resets the drive and stays off for a while. If a drive doesn't tell its size, it's never read ahead. The PC doesn't see any of this.
- With the cache off, there is no read-ahead.

Time for 1 MB in order, in the emulated card, on the DC4030VL-1. "Busy" means a PC that asks again after 50 us, "normal" after 1.5 ms:

| Sectors a read | Before | Busy | Normal |
|---|---|---|---|
| 4 | 1102 ms | 793 ms | 569 ms |
| 8 | 852 ms | 703 ms | 583 ms |
| 64 | 571 ms | 556 ms | 522 ms |

4.6 and 4.50 gain the same way, but were slower to begin with. **It can cost a little:** 1 sector at a time with almost no pause is 4% slower on 4.6, and
standard reads (`20h`) without a pause are up to 11% slower with a slow drive. With our Windows driver's test, which is mostly random, the result is
between 9% slower and 10% faster. These are the emulator's times: a real drive reads a whole track into its own buffer, so it will differ.

### 13. A drive that refuses a command stops the card (Promise's bug)

When a drive refuses a command, the firmware resets it and marks the command to be sent again. The main loop only does that while unwritten data is
waiting. Without any, the card hangs until the PC resets it.
**Fix:** the main loop now always sends it again (`raidle` in `Build\ahead.inc`).

**Not fixed:** when the PC itself reads a bad sector, the card still stops answering, as with Promise's firmware.

## Not changed

- **Version:** stays 4.6 with board type 43h, unless you want a different stamp.
- **MULTIPLE / DMA:** stays out of this step (see PLAN.md, Phase 3).

## How it will be built

- Patches are applied over the original image. Changes that don't fit in place
  become a `call` to a stub in the unused space (4.6 has about 10.7 KB of zero
  runs in its code image).
- A Perl step then fixes the word checksum to 0000h and splits the image into two
  16 KB EPROMs (even/odd, 27C128).
- A byte-compare against the original lists every changed byte, so nothing changes
  by accident.
