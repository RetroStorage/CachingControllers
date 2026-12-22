# Emulating the Promise caching VLB cards in 86Box: feasibility and design

Written 2026-12-20, updated the same day after building it. Everything about the hardware
here is worked out from the ROMs: the 4.50, 4.6, 2.3 and 1.3 (DC420) firmware and the V4.44
host BIOS. Results are in `README.md`. **Nothing has
been checked against a real card.**

## Verdict

Low-level emulation works, and was simpler than expected:

- The firmware uses a small, regular set of registers. Its own self-tests exercise
  most of them, which tells us what the hardware must answer.
- The on-card CPU has no on-chip peripherals in use and only **one** interrupt (NMI),
  so a small interpreter is enough.
- All disk and cache traffic goes through two block engines that move whole sectors.
  They can be modelled as memory copies.

The high-level fallback (section 5) isn't needed for the firmware tests.

How sure each point is:

| Mark | Meaning |
|---|---|
| **K** | Known: the firmware or BIOS can't work any other way |
| **I** | Inferred: fits every use in the code, but another meaning is possible |
| **G** | Guess: the code writes it and never depends on the answer, or the value is arbitrary |

Addresses are offsets in the 32 KB code image of firmware 4.50 (card address
F800:offset). Below 7C00h, 4.6 is the same.

## 0. The chips

From The Retro Web's board pages, whose part lists may contain errors. The PDC20230C column is
Douglar's, who has the cards; it corrects The Retro Web's PDC20230B for the DC4030VL-1.

| Card | CPU | Gate array | Host-side IDE logic | Other |
|---|---|---|---|---|
| DC200 (ISA) | not listed here | not listed here | PAL logic | |
| DC4030VL | 80286-16 (Siemens SAB80286-16) | PDC20130A | PAL logic | PC8477 floppy |
| DC4030VL-1 | 80286-12 (AMD) | PDC20130A | PDC20230C | PC8477 floppy |
| DC4030VL-2 | 80286-20 (Harris CS80C286-20) | PDC20130A | PDC20230C | PDC20330A, PC8477 floppy |
| EIDE4030Plus | 80286-20 (CS80C286-20) | PDC20130A | PDC20230C | PDC20330A, FDC37C666GT super I/O, and a third, plain ISA IDE port for CD-ROM or tape |
| DC420 | 80286-20 (CS80C286-20) | PDC20130A | PDC20230C | W83757; one IDE connector, no SIMM sockets listed |

- The four DC4030/EIDE4030 cards have four 30-pin SIMM sockets.
- The PDC20130A is on every listed card, so it is probably behind most card-side ports (I).
- Only the two cards with a PDC20330A have firmware that uses ports 52h-58h, so those ports may be its (I).
- The PAL cards have no PDC20230 programming mode, so their host side may differ from this model.
- The third IDE port of the EIDE4030Plus isn't emulated.

## 1. The gate array, from the card's side

### Memory map

| Card address | What | |
|---|---|---|
| 00000–3FFFF | First 256 KB of cache RAM, always there. Holds the vectors, stack (0020:00FC), work area (DS = 0030h) and buffer headers | K |
| 40000–7FFFF | 256 KB window, bank chosen by port 08h | K |
| 80000–F7FFF | Not used by the firmware (one debug stub reads E000h) | I |
| F8000–FFFFF | Firmware ROM | K |

The RAM is linear, up to 16 MB, and the two block engines address it in **256-byte
units** (a 16-bit number reaches 16 MB). A buffer header's first word is that number.
Bit 0 of the word is a flag, because sectors are 512-byte aligned. **K**

**Port 08h**: bits 2–7 are the bank number (256 KB each) in the window. The normal
value is 04h (bank 1), which makes the first 512 KB linear. **K**

**Port 04h**: DRAM size. The reset code writes F879h, then probes for address
wrap-around in the two SIMM banks (the second starts at 8 MB while probing) and writes
the real layout: low byte = first bank, high byte = total, in 512 KB units minus one,
times 8. Bit 0 is set when the banks differ. It can be read back. **I**

### Interrupts: one line, NMI

The interrupt vector the firmware installs is type 2 (NMI), and it never relies on
STI. The gate array does the masking.

| Port | Role | |
|---|---|---|
| 14h read | Pending sources, one bit each. **Reading clears them**: every reader ORs the result into a software copy at [35Dh] and works from that | I |
| 16h r/w | Source enable mask, same bit order (F7h at reset, 1FFh from the table) | I |
| 0Ch write (any value) | Block interrupts. Used at the start of every critical section | K |
| 0Ch read | Allow interrupts again | K |
| 0Eh write (any value) | End of interrupt: a source still pending may interrupt again | K |
| 02h read, bit 13 | Interrupts are blocked | I |
| 02h read, bit 14 | No interrupt in service | I |

Sources in port 14h, from the dispatch table at 4A5Fh:

| Bit | Handler | Source | |
|---|---|---|---|
| 0 | 4C94h | Drive engine finished a sector | K |
| 1 | 4D6Ch | Host engine finished its last sector | K |
| 2 | 508Eh | Host wrote the command register | K |
| 3 | 5088h | Unused: only cleared | I |
| 4 | 60F8h | Host soft reset (3F6h bit 2) | K |
| 5 | 611Ch | Drive interrupt, channel 0 | K |
| 6 | 6283h | Drive interrupt, channel 1 | K |
| 7 | 63FAh | Timer tick: counts down four timeouts at [147Ch] | K |
| 8 | 6417h | Unused: only cleared | I |

The **tick period** isn't in the code (G). Timeouts of 920 ticks for a drive reset and
20 ticks before idle write-back suggest 10 to 50 ms. The model uses 30 ms, as a
constant.

### Host task file

| Port | Host register | |
|---|---|---|
| 20h write | Error (1F1h read) | K |
| 22h | Features (1F1h write) | K |
| 24h, 26h, 28h, 2Ah, 2Ch | 1F2h–1F6h. **One shared latch each**: the self-test at 0850h writes and reads them back, and the BIOS reads back what the card put there | K |
| 2Eh read | Command (1F7h write) | K |

Writing a command makes the host status BUSY and raises interrupt source 2. **K**

**1Ah write**: host status. **K** unless marked:

| Bit | Meaning |
|---|---|
| 7 | BUSY whenever the host engine isn't offering data. So 90h between sectors means "take this sector, then wait", and 10h on the last one means "take this sector, then done" |
| 5 | Corrected data (status bit 2). Set for buffers whose header flag is 0800h (I) |
| 4 | Raise the host IRQ |
| 0 | Error (status bit 0) |

**1Ah read:**

| Bit | Meaning | |
|---|---|---|
| 2 | Host is still holding soft reset | K |
| 4 | The last host IRQ hasn't been acknowledged. The firmware waits for 0 before raising the next one | I |
| 6 | Host engine idle: the host has taken or sent all its data | I |

**1Ch r/w**: the drives' own READY, FAULT and SEEK DONE bits: low nibble for drive 0,
high nibble for drive 1. The gate array uses them to make up host status bits 6–4. **K**

So the status the host reads is:

```
DRQ (host engine has data or wants data)  ->  ready/seek bits + 08h
otherwise, 1Ah bit 7 set                  ->  80h
otherwise                                 ->  ready/seek bits + error + corrected
```

### Host engine (card RAM ↔ 1F0h)

| Port | Role | |
|---|---|---|
| 38h | Address of the current sector, in 256-byte units. Bit 0 set = more sectors follow | K |
| 3Ah | Segment of the next descriptor. Its word 0 is the next address (with the same bit 0), word 2 the segment after it | K |
| 18h | 0 = stop, 8 = card to host, 4 = host to card | K |
| 3Eh, 76h read | The next-descriptor pointer as the engine moves along the chain | I |
| 0Ah read, low byte | Words still moving on the host side; 0 when quiet | I |
| 02h read, bits 8–11 | Host FIFO not empty | I |

The buffer headers *are* the descriptors: +0 address, +2 next header. That's how one
F2h command streams many cached sectors without the card's CPU touching the data.
The end-of-chain interrupt (source 1) comes once, after the last sector. (I: the
15-sector self-test at 0905h only makes sense that way.)

Port 24h (1F2h) is **not** counted down by the hardware. The firmware updates it, and
the BIOS reads it to learn how many sectors are ready.

### Drive engine and drive

| Port | Role | |
|---|---|---|
| 40h–4Eh | The drive's task file (data … status/command), on the channel chosen by 70h | K |
| 6Ch | Drive device control (3F6h): 04h = reset, 08h = normal | K |
| 70h bit 0 | Drive channel. Also set to 1 around EEPROM and 52h–56h accesses, so it may be a register bank select as well | K / I |
| 30h | Buffer address, 256-byte units | K |
| 06h | Bit 5 = direction (1 = drive to card), bit 4 rising = move one sector, 40h = stop and give the drive bus back to the CPU | K |
| 0Ah read, high byte | Drive engine busy; the firmware waits for 0 before touching the drive | I |

The firmware uses single-sector READ/WRITE (20h/30h), 91h, 10h, ECh, 40h, 50h, 70h
and whatever the host sends through F9h/FEh-style commands.

### Configuration

| Port | Role | |
|---|---|---|
| 50h | Settings EEPROM, 93C46 (64 × 16): bit 0 CS, bit 1 DI, bit 2 clock, bit 3 DO | K |
| 52h | Option ROM address: 2 = C8000h … 7 = DC000h, 16 KB steps. Set from EEPROM word 0 bits 8–10; 0 and 1 mean 6 (D8000h) | K (matches the BIOS's own table at 26EAh) |
| 54h | Host IRQ, active low: bit 1 = IRQ 14, bit 0 = IRQ 12, bit 2 = IRQ 15 | K |
| 56h | Bit 0 = not "Turbo", bit 1 = bank interleave. No visible effect known | G |
| 58h | 3 at reset | G |
| 02h bit 7, bit 6 | Board straps. Bit 7 picks the name setup shows ("DriveCache DC4030VL-2" or "Caching Disk Controller"). Bit 6 = 1 means primary controller, IRQ 14; 0 with a blank EEPROM means secondary, IRQ 15 (firmware 4.6). The model defaults to 1 | I |
| 10h, 72h, 78h, 7Ah, 7Ch, 7Eh | Written once from a table at 43C4h | G |
| 00h | LED and error-code blinker (1 to 8 blinks) | K |

### Host-side extras (from the BIOS)

- 1F2h read three times in a row unlocks 32-bit data transfers.
- A longer unlock sequence (1F2h, 3F6h, 3F6h, 1F2h, 1F2h) opens a timing register
  at 1F2h. Reading 1F5h closes it. It's the same trick as on Promise's PDC20230.
- The status is also at 3F6h, without acknowledging the IRQ (I, standard ATA).
- **The last 128 bytes of the option ROM window are RAM.** With its own INT 13h handler
  chosen ("Fast"), V4.44 keeps the old INT 13h vector and both drive tables at 3F80h-3FB9h of its own
  window (DFF8:0000 at DC000h), and writes them with plain memory writes. Without that RAM DOS
  stops on a divide error at boot. **K** that it exists on the DC4030VL-2, **G** for the size and
  for the other cards. A PC that shadows this address range would break it on a real card too.

### Vendor commands (host command F0h and up)

The names are from Peter Denison's page on the Linux pdc4030 driver, whose source was Promise support.
The registers were read from the firmware and seen in the V4.44 traces.

**F0h** needs 1F3h = F3h (0729h). The **sub-command is in 1F6h** (0731h). 1F2h is a parameter of the
sub-command: `[si+2]` at 0F64h is the test number of sub-command 05h, not the sub-command. The firmware copies
1F1h-1F7h to `[si+1]`-`[si+7]`. The answer is in 1F3h: 50h = done, 70h = failed.

| 1F6h | What | Parameters |
|---|---|---|
| 00h | Firmware checksum | |
| 01h | Host interface test | 1F2h = test 1-5. 4 and 5 use RAM that holds the cache tags on cards over 4 MB |
| 02h | Drive interface test | 1F1h = drive, 1F2h = test. Test 2 rewrites LBA 1 with its own data |
| 04h, 05h | DRAM tests, used by V4.44's memory test | 1F2h = block or test number |
| 10h | Get controller configuration (512 bytes) | |
| 11h | Flush the cache | |
| 13h | Change the cache mode | 1F2h = 1 write-back, 2 write-through, 3 off |
| 14h | Return the "PTI" signature | listed on that page; not checked here |
| 20h | Identify drive | 1F1h = drive |
| 21h | Memory interleave | |
| 22h | Write the EEPROM (512 bytes) | |

| Command | What |
|---|---|
| F1h, F4h, F5h, F9h | Restore, verify, format, set geometry |
| F2h, F3h | Block read and write by sector number |

`linux/drivers/block/pdc4030.c` (2.3.x) is an independent reference for this protocol. The model hasn't been
compared with it.

### The other cards

| Card | Difference |
|---|---|
| EIDE4030Plus (4.6) | Same registers. Reads strap 02h bit 6 at reset. Its V3.3 BIOS uses only standard IDE commands |
| DC4030VL, DC4030VL-1 (1.2, 2.3) | No 52h–58h. EEPROM on a **word** port 50h: control bits as above, data out on **bit 15**. The high byte then takes the ROM address (default 7 = DC000h), and the same word also goes to 3Ah |
| DC420 (1.3) | No EEPROM, no ROM, no 52h–58h, and a different RAM test at reset. Later |

## 2. The on-card CPU

**A small separate interpreter.** 86Box's 808x/286/386 cores keep their state in one
global `cpu_state`, and use the PC's own memory map and I/O tables. Running a second
CPU on them would mean swapping all that state on every slice. That's far more work
and risk than a real-mode interpreter of about 1,100 lines:

- the real-mode instructions the firmware uses: 8086, plus the 186 ones (`shift r,imm`, `push imm`, `imul r,r,imm`,
  `pusha`/`popa`, `ins`/`outs`, `enter`/`leave`, `bound`)
- **NMI is blocked from the moment it is taken until the next IRET, as on an 80286.** The
  firmware needs this (**K**): its interrupt handler lets the gate array interrupt again (`out 0Eh`)
  *before* `popa`/`iret`, and at 5B7Dh it runs an IRET only to unblock NMI. On an 80186 it would
  nest without limit. The cards do have an 80286 (section 0). Protected-mode instructions stop the
  model, and the firmware doesn't use them
- memory and I/O through callbacks; no prefetch or bus timing
- NMI, trap on divide error, HLT; no other interrupts

**Speed.** The chips are rated 12, 16 or 20 MHz (section 0), but the clock they run at isn't known (G).
The model charges 80186 cycle counts against 16 MHz. A real 286 needs fewer clocks for most instructions, so a
20 MHz part is closer to 30 MHz on this scale (rough estimate). `pctest` was therefore run from 12 to 40 MHz:
see README.md. Rebuild with `-DPCARD_HZ=20000000` to change it.

Unknown opcodes and jumps outside the ROM stop the card and write its state to the
log. That's the main tool for finding patch mistakes.

## 3. The host side in 86Box

**One controller device** (`hdc`), VLB, next to the existing VLB IDE boards. It appears
in Settings → Storage controllers.

| Part | How |
|---|---|
| Option ROM | `mem_mapping` of 16 KB, moved when the firmware writes port 52h. The image is a setting |
| 1F0h–1F7h, 3F6h | `io_sethandler`, 8/16/32-bit data. The card has its own task file, so 86Box's IDE code isn't used |
| Second address (170h) | With the BIOS's "Dual-controller: Secondary" setting. Later |
| IRQ | 14, 12 or 15 from port 54h. Raised by 1Ah bit 4, dropped by reading 1F7h or writing a command, gated by 3F6h bit 1 |
| Time | A timer runs the card's CPU in slices of a few µs. A host access to the card first brings it up to the present, so status polling sees the right state |

**Settings:** firmware image (one 32 KB file, or an E/O pair), BIOS image, cache size
(512 KB to 16 MB), log on/off. The EEPROM is saved with the machine's NVRAM.

**The images are files you choose, not part of 86Box**, so original and patched ROMs
can be swapped without a rebuild.

## 4. The drive side

A small ATA drive model behind ports 40h–4Eh, one per drive, up to four (two
channels). It's separate from 86Box's IDE code because that is tied to the PC's own
ports and interrupts.

- **Images:** 86Box hard disks set to bus IDE, channels 0:0 to 1:1, through
  `hdd_image_read`/`hdd_image_write`. Every image type 86Box knows works.
- **Commands:** 10h, 20h/21h, 30h/31h, 40h/41h, 70h, 90h, 91h, ECh, and the power
  commands. Everything else is aborted, as a drive would.
- **Addressing:** CHS (with the 91h translation in effect) and LBA28.
- **Checks:** an address off the end of the disk returns IDNF (10h), so wrong-address
  bugs show as errors, not silent wraps. Every command can be logged with the address
  it decoded to.
- **IDENTIFY:** geometry capped at 16383/16/63, words 60–61 with the real size,
  word 49 LBA. A setting can turn LBA off to act as an old drive.
- **Timing:** a fixed short delay (0.3 ms) per command. Real seek times can come from
  86Box's `hdd_timing_*` later.

## 5. High-level fallback

If the firmware couldn't be run, the same host side could sit on a C model of its
behaviour: the task file, IDENTIFY, 2xh/3xh, F2h/F3h with "sectors ready" in 1F2h,
F0h configuration (magic F3h in 1F3h, sub-command in 1F6h), the EEPROM and a plain
write-through cache. That's about 500 lines and would boot DOS through the original
BIOS. It would test **BIOS** patches only, not firmware patches, so it's kept only as
a fallback.

## 6. How it's built

```
86Box\
  DESIGN.md        this file
  README.md        how to build and run; test results
  core\            the card, with no 86Box code in it
    cpu186.c/.h      the interpreter
    pcard.c/.h       gate array, engines, EEPROM, drives
  test\            pctest: runs the card from the command line
  device\          hdc_promise_cache.c: glue to 86Box
  re\              disassemblies and the scripts that made them
  tree\            86Box source (local clone of the XTusb copy) + patch
```

The core is plain C with callbacks, so the same code runs in 86Box and in **`pctest`**.
`pctest` plays the PC's part: it sends commands, moves data and checks it. Firmware
patches can then be tested in seconds, on sparse images of any size, in every cache
mode, without booting an operating system. 86Box stays the test for the BIOS and for
real operating systems.

| Milestone | Test |
|---|---|
| (a) reset to idle | `pctest`: no blink codes, host status 50h |
| (b) BIOS and setup | 86Box: V4.44 shows the firmware version, F2 setup reads and saves |
| (c) DOS through the card | `pctest` random read/write/compare in each cache mode; then DOS in 86Box |
| (d) past 8 GB | `pctest` above 256 MB, 8 GB, 8.4 GB and at the end of a large image, original against patched; then an LBA operating system in 86Box |

## 7. What this can and can't prove

- **It can show** wrong addresses, broken cache lookups, lost or misplaced writes,
  crashes, bad jumps, checksum mistakes, and BIOS protocol errors.
- **It can't show** timing faults, races finer than the model, whether MULTIPLE or
  DMA work on the real transfer engines, or whether one board's firmware runs on
  another board's gate array.
- **A pass isn't proof for hardware**, because the gate array model comes from the same
  firmware it runs. The original firmware behaving normally is what makes the model
  credible; a patched one is judged against that.

## 8. What real hardware could settle

1. The crystal next to the 80286: its real clock.
2. RAM fitted, and whether both SIMM banks matter.
3. The tick: time from the last write to the drive LED coming on in Turbo mode is
   20 ticks, plus the seek.
4. A dump of the settings EEPROM.
