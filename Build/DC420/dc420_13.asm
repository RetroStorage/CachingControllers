; Promise DC420 firmware 1.3 (board type 45h), patched for LBA up to 128 GB.
; It's the same patch as ..\FW46\fw46.asm, moved to this firmware's addresses. The DC420
; has tables for two drives, and most of its variables are at other addresses.
; Built by ..\build_fw.pl, which writes orig.bin (the original 32 KB code image,
; CS = F800h) next to this file. Every patch below replaces exactly the bytes
; named on its ;@expect line; the build checks them against the original.
;
; What changes (see ..\..\FW46_CHANGES.md):
;  1. Cache tag high word becomes  drive<<12 | LBA bits 16-27  (was drive<<8 | bits 16-23),
;     so the 32-bit tag is drive:LBA28 and compares, ordering and carries work as before.
;  2. Code that reads the drive out of a tag shifts it down by 4; the dirty-band
;     bookkeeping keeps its old drive<<8 | bits 16-23 key (bands 8 GB apart share a key).
;  3. Commands the card makes on its own (flush, read miss, Promise F2h/F3h with
;     the cache off) use CHS below cylinder 16383 as before, and LBA above it.
;  4. F2h/F3h take LBA bits 24-27 from the drive/head register (V4.44 already sends them).
;  5. Cache off: the 11-bit cylinder masks on reads and writes are gone. They cut LBA
;     addresses above 256 MB, and CHS cylinders above 2047; the cached path has no mask.
;  6. A write that crosses a 128 MB boundary no longer hangs the card (see topslot).
;     A read miss blocks interrupts before it edits the cache lists. The originals skip the
;     block when the drive is busy, which can corrupt the lists.

        bits 16
        cpu 186

%define ORIG 'orig.bin'
%assign POS 0

; copy original bytes from POS up to %1
%macro COPYTO 1
  %if (%1) < POS
    %error COPYTO going backwards
  %endif
        incbin ORIG, POS, (%1)-POS
  %assign POS (%1)
%endmacro
; pad the patch with NOPs to %1 (errors if the patch is too long)
%macro PADTO 1
        times (%1)-($-$$) nop
  %assign POS (%1)
%endmacro
; one-instruction replacements: call a stub, pad with NOPs
; jump over the leftover bytes of a longer replaced block
%macro JPADTO 1
        jmp short %%e
        times (%1)-($-$$) nop
%%e:
  %assign POS (%1)
%endmacro
%macro CALLAT 3                 ; addr, stub, original length
        COPYTO %1
        call %2
        PADTO (%1)+(%3)
%endmacro

; firmware RAM (DS) used by the stubs
HS_TAB    equ 13FAh             ; word per drive (2): heads * sectors per track
SPT_TAB   equ 13F4h             ; byte per drive: sectors per track + 1
SAVEPOS   equ 0334h             ; word: high half of the current request's tag
CHS_LIMIT equ 16383             ; first cylinder that needs LBA

; F2h tells the PC "no data yet, wait for my interrupt" by writing 1F6h. The originals write 01h, but bit 0 is
; also bit 24 of the PC's sector number, so above 8 GB a cache hit can look like a miss. 81h can't be an address:
; bits 4-7 are 0 in an F2h request. Bit 0 stays set for Promise's own driver.
MISSMARK  equ 81h

section .text start=0

;---------------------------------------------------------------- main loop: read ahead (ahead.inc)
;@expect 0225 E5 0C 8B 1E 30 03
        CALLAT 0225h, raidle, 6

;---------------------------------------------------------------- dirty-band scan
;@expect 03EC 26 3B 45 0C
        CALLAT 03ECh, cmpband, 4
;---------------------------------------------------------------- dirty-block sweep: turn round inside the table
;@expect 041E C7 07 FF 00 EB 04
        COPYTO 041Eh
        call turn               ; was mov word [bx],0FFh
        db 0EBh, 05h            ; jmp short, same target as before
        PADTO 0424h

;@expect 0464 26 3B 45 0C
        CALLAT 0464h, cmpband, 4
;@expect 04D6 26 3B 45 0C
        CALLAT 04D6h, cmpband, 4
;@expect 0557 26 3B 45 0C
        CALLAT 0557h, cmpband, 4

;---------------------------------------------------------------- run walk (058Dh)
;@expect 05EE 80 D2 00
        COPYTO 05EEh
        adc dx, byte 0          ; was adc dl,0
        PADTO 05F1h
;@expect 0607 26 8A 5D 0D
        CALLAT 0607h, drvtag, 4
;@expect 0611 26 8B 5D 0C
        CALLAT 0611h, bandtag, 4
;@expect 0627 26 8A 5D 0D
        CALLAT 0627h, drvtag, 4
;@expect 0633 26 8B 5D 0C
        CALLAT 0633h, bandtag, 4
;@expect 0646 26 8B 5D 0C
        CALLAT 0646h, bandtag, 4

;---------------------------------------------------------------- state 0Ah lookup
;@expect 10DD 8A 74 01
        CALLAT 10DDh, tagL, 3   ; LBA branch: was mov dh,[si+1]
;@expect 1113 8A 74 01 80 E6 03
        CALLAT 1113h, tagC, 6   ; CHS branch: was mov dh,[si+1] / and dh,3
;@expect 1171 80 D2 00
        COPYTO 1171h
        adc dx, byte 0
        PADTO 1174h

;---------------------------------------------------------------- 2xh read, cache off
;@expect 14EB 81 64 04 FF 07
        COPYTO 14EBh
        JPADTO 14F0h            ; was and word [si+4],7FFh

;---------------------------------------------------------------- F2h, cache off (state 2Ah)
;@expect 15FE 8A 5C 01 32 FF D1 E3 8B 8F FA 13 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 90 13 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F F4 13 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 15FEh
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 139Ah           ; command block (1390h + 0Ah), as before
        call lin2blk
        JPADTO 1636h

;---------------------------------------------------------------- F3h, cache off (state 2Ch)
;@expect 18C1 8A 5C 01 32 FF D1 E3 8B 8F FA 13 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 90 13 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F F4 13 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 18C1h
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 139Ah
        call lin2blk
        JPADTO 18F9h

;---------------------------------------------------------------- take buffers from the clean list (touch.inc)
;@expect 208E 55 83 EC 08
        COPYTO 208Eh
        jmp near alloc
        PADTO 2092h

;---------------------------------------------------------------- cache set-up (ahead.inc)
;@expect 2125 B9 00 40 8C D8 8E C0
        CALLAT 2125h, rainit, 3

;---------------------------------------------------------------- mark dirty
;@expect 2420 26 8A 5D 0D
        CALLAT 2420h, drvtag, 4
;@expect 242A 26 8B 5D 0C
        CALLAT 242Ah, bandtag, 4
;@expect 26C2 26 8A 5D 0D
        CALLAT 26C2h, drvtag, 4
;@expect 2859 26 8A 5D 0D
        CALLAT 2859h, drvtag, 4

;---------------------------------------------------------------- delayed write: tag -> drive command
;@expect 463A 26 8A 5D 0D 32 FF 88 5C 0B D1 E3 8B 8F FA 13 D1 EB 26 8B 45 0A 26 8B 55 0C 81 E2 FF 00 F7 F1 89 44 0E 8B C2 33 D2 8A 8F F4 13 FE C9 32 ED F7 F1 88 44 10 42 88 54 0D
        COPYTO 463Ah
        mov ax, [es:di+0Ah]
        mov dx, [es:di+0Ch]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        push si
        add si, byte 0Ah        ; command block at 13C8h + 0Ah
        call lin2blk
        pop si
        JPADTO 4671h

;@expect 46FA 26 8A 5D 0D
        CALLAT 46FAh, drvtag, 4
;@expect 4704 26 8B 5D 0C
        CALLAT 4704h, bandtag, 4
;@expect 498D 26 8A 5D 0D
        CALLAT 498Dh, drvtag, 4
;@expect 4997 26 8B 5D 0C
        CALLAT 4997h, bandtag, 4

;---------------------------------------------------------------- band limits (cached read)
;@expect 4F1E 8A 1E 35 03
        CALLAT 4F1Eh, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 4F25 39 87 06 15 7F 04 89 87 06 15
        CALLAT 4F25h, topslot, 10

;@expect 4F2F A1 34 03 25 FC FF
        CALLAT 4F2Fh, band374, 6

;---------------------------------------------------------------- F2h early match in the interrupt path
;@expect 5088 3A 47 05
        CALLAT 5088h, f2match, 3
;@expect 50DD C7 44 06 00 F2
        CALLAT 50DDh, f2keep, 5

;---------------------------------------------------------------- F3h takes buffers from the clean list (touch.inc)
;@expect 516B 8B 1E 30 15
        COPYTO 516Bh
        call f3take
        PADTO 516Fh

;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 5225 B0 01 E6 2C
        COPYTO 5226h
        db MISSMARK
        PADTO 5227h

;---------------------------------------------------------------- F2h, cache on: build tag
;@expect 5248 8A 74 01
        CALLAT 5248h, tagR, 3   ; dh = drive/head register here

;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 52CB 8C 44 04 26 8B 05
        COPYTO 52CBh
        call hitf2
        PADTO 52D1h

;@expect 52E6 80 D2 00
        COPYTO 52E6h
        adc dx, byte 0
        PADTO 52E9h
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 5372 8C 44 04 26 8B 05
        COPYTO 5372h
        call hitf2
        PADTO 5378h

;@expect 5396 80 D2 00
        COPYTO 5396h
        adc dx, byte 0
        PADTO 5399h
;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 53BB B0 01 E6 2C
        COPYTO 53BCh
        db MISSMARK
        PADTO 53BDh
;@expect 543E B0 01 E6 2C
        COPYTO 543Fh
        db MISSMARK
        PADTO 5440h
;@expect 54BA 80 D2 00
        COPYTO 54BAh
        adc dx, byte 0
        PADTO 54BDh
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 5530 8C 44 04 26 8B 05
        COPYTO 5530h
        call hitf2
        PADTO 5536h

;@expect 554B 80 D2 00
        COPYTO 554Bh
        adc dx, byte 0
        PADTO 554Eh

;---------------------------------------------------------------- read miss: fetch from the drive
;@expect 5606 8A 1E 4F 03 32 FF D1 E3 8B 8F FA 13 D1 EB A1 4C 03 8B 16 4E 03 81 E2 FF 00 F7 F1 89 44 04 8B C2 33 D2 8A 8F F4 13 32 ED FE C9 F7 F1 88 44 06 42 88 54 03
        COPYTO 5606h
        mov ax, [34Ch]
        mov dx, [34Eh]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        call lin2blk
        JPADTO 5639h

;---------------------------------------------------------------- read miss: block interrupts before the busy test
;@expect 564E 83 3F 01 75 1E 89 1E 7E 13 C7 47 14 08 00 C7 06 80 13 04 00 E7 0C
        COPYTO 564Eh
        out 0Ch, ax             ; was after the branch, so the list edits ran with interrupts on
        cmp word [bx], byte 1
        db 75h, 1Ch             ; jnz, same target as before
        incbin ORIG, 5653h, 15
        PADTO 5664h
;@expect 56A4 7E 11
        COPYTO 56A4h
        db 7Eh, 0Fh             ; jng: land on the in ax,0Ch that ends the block
        PADTO 56A6h
;@expect 56B5 E5 0C E9 3C 09
        COPYTO 56B5h
        jmp endmiss             ; was in ax,0Ch, then jmp
        PADTO 56BAh

;---------------------------------------------------------------- F3h, cache on: build tag
;@expect 56D8 8A 64 01
        CALLAT 56D8h, tagA, 3   ; was mov ah,[si+1]

;@expect 5832 80 16 34 03 00
        COPYTO 5832h
        adc word [SAVEPOS], byte 0   ; was adc byte [334h],0
        PADTO 5837h
;@expect 586C 8A 1E 35 03
        CALLAT 586Ch, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 5873 39 87 06 15 7F 04 89 87 06 15
        CALLAT 5873h, topslot, 10

;@expect 587D A1 34 03 25 FC FF
        CALLAT 587Dh, band374, 6

;---------------------------------------------------------------- "same read again" shortcut
;@expect 59D0 8B 3E E6 00 B9 04 00 F3 A7
        COPYTO 59D0h
        call repeat             ; was mov di,[0E6h] / mov cx,4 / repe cmpsw
        PADTO 59D9h

;---------------------------------------------------------------- 2xh read, cache on
;@expect 5A19 8A 4C 03 8A 6C 04
        COPYTO 5A19h
        mov cx, [si+3]          ; LBA bits 0-15
        mov dh, [si+6]          ; LBA bits 24-27 (dl = bits 16-23 follows)
        PADTO 5A1Fh
;@expect 5A57 8A 74 01
        CALLAT 5A57h, tagR, 3

;---------------------------------------------------------------- 2xh, first sector in the cache (touch.inc)
;@expect 5AA2 2A ED 8A 4C 02
        COPYTO 5AA2h
        call hit1
        PADTO 5AA7h

;---------------------------------------------------------------- 2xh, next sector in the cache (touch.inc)
;@expect 5BD3 8C 44 04 83 C6 10
        COPYTO 5BD3h
        call hitn
        PADTO 5BD9h

;@expect 5BE0 80 D2 00
        COPYTO 5BE0h
        adc dx, byte 0
        PADTO 5BE3h
;@expect 5C6C 80 D2 00
        COPYTO 5C6Ch
        adc dx, byte 0
        PADTO 5C6Fh

;---------------------------------------------------------------- 3xh write, cache off
;@expect 5D09 81 64 04 FF 07
        COPYTO 5D09h
        JPADTO 5D0Eh            ; was and word [si+4],7FFh

;---------------------------------------------------------------- 600Bh: address of the current command
;@expect 6027 8A 4C 03 8A 6C 04
        COPYTO 6027h
        mov cx, [si+3]
        mov dh, [si+6]
        PADTO 602Dh
;@expect 6065 8A 74 01
        CALLAT 6065h, tagC, 3

;@expect 61FA 26 8A 5D 0D
        CALLAT 61FAh, drvtag, 4

;================================================================ new code in the unused area
;@expect 6500 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
        COPYTO 6500h

; DH = drive<<4 | (DH & 0Fh); drive from [si+1]. Flags changed.
tagC:   and dh, 0Fh
        push ax
        mov al, [si+1]
        and al, 3
        shl al, 4
        or dh, al
        pop ax
        ret

; The same for a read, and note it for the read-ahead.
tagR:   call tagC
        jmp ranote

; LBA branch: bits 24-27 are in the (already masked) drive/head byte.
tagL:   mov dh, [si+6]
        jmp short tagC

; F3h: AH = drive<<4 | LBA bits 24-27
tagA:   push dx
        mov dh, [si+6]
        call tagC
        mov ah, dh
        pop dx
        ret

; BL = drive number from a tag
drvtag: mov bl, [es:di+0Dh]
        shr bl, 4
        ret

; BX = tag high word in the old band-key form (drive<<8 | bits 16-23)
bandtag:
        mov bx, [es:di+0Ch]
        shr bh, 4
        ret

; CMP AX, band key of this tag. Flags are the result.
cmpband:
        push bx
        mov bx, [es:di+0Ch]
        shr bh, 4
        cmp ax, bx
        pop bx
        ret

; BL = drive of the current request
drv375: mov bl, [SAVEPOS+1]
        shr bl, 4
        ret

; AX = band key of the current request, to raise the drive's highest band. The flush never looks
; above it. The key is address bits 23-18, so it starts again at 0 every 8 GB: a write that
; crosses such a boundary ends in band 0, and its blocks in the last band were never found and
; the card hung. A write that ends in the first sectors above a boundary records the last band.
band374:
        mov ax, [SAVEPOS]
        test al, al             ; bits 16-23
        jnz .n
        test ah, 0Fh            ; bits 24-27: 0 = the start of the disk, nothing before it
        jz .n
        cmp word [SAVEPOS-2], 200h
        jae .n
        mov al, 0FCh
.n:     shr ah, 4
        and al, 0FCh
        ret

; End of a read miss. Interrupts are blocked here. Unblock them, unless the drive start has
; saved an event in [328h]. This code can run inside the event loop, which reads [328h] and
; then acts on it: an interrupt in between would handle the same event twice, and the PC
; would get part of one sector and then the next. The main loop handles a saved event and unblocks.
endmiss:
        cmp byte [328h], 0
        jne .r
        in ax, 0Ch
.r:     jmp 5FF6h

; Dirty-block sweep, turning from upwards to downwards. The upward sweep stops one slot past
; the highest recorded one. If that was the last slot (0FFEh), the downward sweep started at
; 1000h, past the end of the table, and could queue whatever is there as a dirty block.
; Start at the last real slot instead.
turn:
        mov word [bx], 0FFh     ; the original code
        cmp word [bx+2], 0FFEh
        jbe .r
        mov word [bx+2], 0FFEh
.r:     ret

; Read command: is it the same as the one before (record at [0E6h])? Then the same buffers are
; sent again. If the PC sends a command before the last handler has moved to a new record, both
; pointers name the same record. The new command then matched itself, and the PC got the
; previous command's data. ZF = same command.
repeat:
        mov di, [0E6h]
        cmp di, si
        je .self
        mov cx, 4
        repe cmpsw
        ret
.self:  or di, di               ; never 0, so ZF = 0: not a repeat
        ret

; End of a write. AX = slot of its last sector (LBA bits 7-17, times 2), BX = drive * 16.
; The flush only looks at slots up to the highest one recorded here, and the original
; recorded just the last sector's. A write that crossed a 128 MB boundary ended at a low
; slot, the blocks at the top of the band were never found, and the card hung. A write is
; at most 256 sectors, so it can only have crossed if it ended in slots 0-2.
topslot:
        cmp ax, 4
        ja .n
        mov word [bx+1506h], 0FFEh
        ret
.n:     cmp [bx+1506h], ax     ; the original code
        jg .r
        mov [bx+1506h], ax
.r:     ret

; F2h repeat check: also require the same LBA bits 24-27 (port 2Ch = host 1F6h).
; ZF = match. Called right after the compares of 1F1h..1F4h.
f2match:
        cmp al, [bx+5]
        jne .r
        push ax
        in al, 2Ch
        xor al, [bx+6]
        test al, 0Fh
        pop ax
.r:     ret

; F2h taken in the interrupt path: keep the drive/head register (was set to 0).
f2keep: push ax
        in al, 2Ch
        mov ah, 0F2h
        mov [si+6], ax
        pop ax
        ret

; Fill a drive command block from a linear sector number.
;   DX:AX = LBA (bits 0-27, DH high nibble clear), BX = drive 0-1, SI = block.
;   Sets [si+1] (drive, plus 4 for LBA) and [si+3..6].
;   Below cylinder CHS_LIMIT it builds the same CHS block the original code did.
lin2blk:
        push cx
        push dx
        push ax
        push bx
        shl bx, 1
        mov cx, [bx+HS_TAB]
        shr bx, 1
        cmp dx, cx
        jae .lba                ; quotient would overflow (also catches HS = 0)
        div cx                  ; AX = cylinder, DX = sector within cylinder
        cmp ax, CHS_LIMIT
        jae .lba
        mov [si+4], ax
        mov ax, dx
        xor dx, dx
        mov cl, [bx+SPT_TAB]
        xor ch, ch
        dec cl
        div cx                  ; AL = head, DL = sector - 1
        mov [si+6], al
        inc dx
        mov [si+3], dl
        mov [si+1], bl
        jmp short .done
.lba:   mov bx, sp
        mov ax, [ss:bx+2]       ; original AX
        mov dx, [ss:bx+4]       ; original DX
        mov bx, [ss:bx]         ; original BX
        mov [si+3], al
        mov [si+4], ah
        mov [si+5], dl
        mov [si+6], dh
        mov al, bl
        or al, 4                ; LBA: 4139h turns this into bit 6 of drive/head
        mov [si+1], al
.done:  pop bx
        pop ax
        pop dx
        pop cx
        ret

; used by touch.inc
A_LIST    equ 152Eh
A_MOVE    equ 2256h
A_ALLOC   equ 208Eh
%include "../touch.inc"

; used by ahead.inc
RA_RAM    equ 0060h             ; 26 bytes the originals don't use
RA_STATE  equ 0330h             ; main loop state
RA_HOST   equ 032Eh             ; what the PC side is doing
RA_DIR    equ 1386h             ; which way the PC side's data goes
RA_EV     equ 0328h             ; events
RA_MODE   equ 0316h             ; cache mode, 3 = off
RA_CMD    equ 137Eh             ; running drive command
RA_BLK    equ 1390h             ; the two command blocks
RA_BLK2   equ 13ACh
RA_HASH   equ 1590h
RA_RES    equ 1540h             ; list of buffers set aside for arriving data
RA_SPARE  equ 154Ah             ; how many
RA_NEED   equ 154Ch             ; how many are promised
RA_KEEP   equ 1554h             ; how many extra to keep
RA_CLEAN  equ 153Ch             ; writes wait when fewer buffers are clean
RA_CHAN   equ 137Dh             ; selected drive channel
RA_RETRY  equ 4526h
RA_HOSTEV equ 4D2Dh
RA_RESET  equ 4029h
RA_XFER   equ 4437h
RA_UNLINK equ 21C5h
RA_INSERT equ 25BDh
RA_APPEND equ 22EFh
%include "../ahead.inc"

        times 7C00h-($-$$) db 0 ; (negative = stubs overflow the free area)
%assign POS 7C00h

        COPYTO 8000h
