; Promise EIDE4030Plus firmware 4.6, patched for LBA up to 128 GB.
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
;  7. A failed cache memory test blinks the LED, as in 4.50. 4.6 runs garbage instead (see ramerr). 4.6 only.
;  8. The card reads ahead when the PC reads in order, and sends a command again that the drive refused (..\ahead.inc).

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
HS_TAB    equ 0A5B6h            ; word per drive: heads * sectors per track
SPT_TAB   equ 149Ch             ; byte per drive: sectors per track + 1
SAVEPOS   equ 0374h             ; word: high half of the current request's tag
CHS_LIMIT equ 16383             ; first cylinder that needs LBA

; F2h tells the PC "no data yet, wait for my interrupt" by writing 1F6h. The originals write 01h, but bit 0 is
; also bit 24 of the PC's sector number, so above 8 GB a cache hit can look like a miss. 81h can't be an address:
; bits 4-7 are 0 in an F2h request. Bit 0 stays set for Promise's own driver.
MISSMARK  equ 81h

section .text start=0

;---------------------------------------------------------------- main loop: read ahead (ahead.inc)
;@expect 0245 E5 0C 8B 1E 70 03
        CALLAT 0245h, raidle, 6

;---------------------------------------------------------------- dirty-band scan
;@expect 040F 26 3B 45 0C
        CALLAT 040Fh, cmpband, 4
;---------------------------------------------------------------- dirty-block sweep: turn round inside the table
;@expect 0441 C7 07 FF 00 EB 04
        COPYTO 0441h
        call turn               ; was mov word [bx],0FFh
        db 0EBh, 05h            ; jmp short, same target as before
        PADTO 0447h

;@expect 0487 26 3B 45 0C
        CALLAT 0487h, cmpband, 4
;@expect 04F9 26 3B 45 0C
        CALLAT 04F9h, cmpband, 4
;@expect 057A 26 3B 45 0C
        CALLAT 057Ah, cmpband, 4

;---------------------------------------------------------------- run walk (5B0h)
;@expect 0611 80 D2 00
        COPYTO 0611h
        adc dx, byte 0          ; was adc dl,0
        PADTO 0614h
;@expect 062A 26 8A 5D 0D
        CALLAT 062Ah, drvtag, 4
;@expect 0634 26 8B 5D 0C
        CALLAT 0634h, bandtag, 4
;@expect 064A 26 8A 5D 0D
        CALLAT 064Ah, drvtag, 4
;@expect 0656 26 8B 5D 0C
        CALLAT 0656h, bandtag, 4
;@expect 0669 26 8B 5D 0C
        CALLAT 0669h, bandtag, 4

;---------------------------------------------------------------- state 0Ah lookup
;@expect 12C0 8A 74 01
        CALLAT 12C0h, tagL, 3   ; LBA branch: was mov dh,[si+1]
;@expect 12F6 8A 74 01 80 E6 03
        CALLAT 12F6h, tagC, 6   ; CHS branch: was mov dh,[si+1] / and dh,3
;@expect 1354 80 D2 00
        COPYTO 1354h
        adc dx, byte 0
        PADTO 1357h

;---------------------------------------------------------------- 2xh read, cache off
;@expect 1750 81 64 04 FF 07
        COPYTO 1750h
        JPADTO 1755h            ; was and word [si+4],7FFh

;---------------------------------------------------------------- F2h, cache off (state 2Ah)
;@expect 1863 8A 5C 01 32 FF D1 E3 8B 8F B6 A5 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 1A 14 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F 9C 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 1863h
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 1424h           ; command block (141Ah + 0Ah), as before
        call lin2blk
        JPADTO 189Bh

;---------------------------------------------------------------- F3h, cache off (state 2Ch)
;@expect 1B26 8A 5C 01 32 FF D1 E3 8B 8F B6 A5 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 1A 14 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F 9C 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 1B26h
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 1424h
        call lin2blk
        JPADTO 1B5Eh

;---------------------------------------------------------------- take buffers from the clean list (touch.inc)
;@expect 2109 55 83 EC 08
        COPYTO 2109h
        jmp near alloc
        PADTO 210Dh

;---------------------------------------------------------------- cache set-up (ahead.inc)
;@expect 21A0 B9 00 40 8C D8 8E C0
        CALLAT 21A0h, rainit, 3

;---------------------------------------------------------------- mark dirty
;@expect 25A2 26 8A 5D 0D
        CALLAT 25A2h, drvtag, 4
;@expect 25AC 26 8B 5D 0C
        CALLAT 25ACh, bandtag, 4
;@expect 283C 26 8A 5D 0D
        CALLAT 283Ch, drvtag, 4
;@expect 29D3 26 8A 5D 0D
        CALLAT 29D3h, drvtag, 4

;---------------------------------------------------------------- delayed write: tag -> drive command
;@expect 4674 26 8A 5D 0D 32 FF 88 5C 0B D1 E3 8B 8F B6 A5 D1 EB 26 8B 45 0A 26 8B 55 0C 81 E2 FF 00 F7 F1 89 44 0E 8B C2 33 D2 8A 8F 9C 14 FE C9 32 ED F7 F1 88 44 10 42 88 54 0D
        COPYTO 4674h
        mov ax, [es:di+0Ah]
        mov dx, [es:di+0Ch]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        push si
        add si, byte 0Ah        ; command block at 1452h + 0Ah
        call lin2blk
        pop si
        JPADTO 46ABh

;@expect 473F 26 8A 5D 0D
        CALLAT 473Fh, drvtag, 4
;@expect 4749 26 8B 5D 0C
        CALLAT 4749h, bandtag, 4
;@expect 49D2 26 8A 5D 0D
        CALLAT 49D2h, drvtag, 4
;@expect 49DC 26 8B 5D 0C
        CALLAT 49DCh, bandtag, 4

;---------------------------------------------------------------- band limits (cached read)
;@expect 4F5D 8A 1E 75 03
        CALLAT 4F5Dh, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 4F64 39 87 C2 A5 7F 04 89 87 C2 A5
        CALLAT 4F64h, topslot, 10

;@expect 4F6E A1 74 03 25 FC FF
        CALLAT 4F6Eh, band374, 6

;---------------------------------------------------------------- F2h early match in the interrupt path
;@expect 50CA 3A 47 05
        CALLAT 50CAh, f2match, 3
;@expect 5123 C7 44 06 00 F2
        CALLAT 5123h, f2keep, 5

;---------------------------------------------------------------- F3h takes buffers from the clean list (touch.inc)
;@expect 51B1 8B 1E D4 14
        COPYTO 51B1h
        call f3take
        PADTO 51B5h

;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 5260 B0 01 E6 2C
        COPYTO 5261h
        db MISSMARK
        PADTO 5262h

;---------------------------------------------------------------- F2h, cache on: build tag
;@expect 5283 8A 74 01
        CALLAT 5283h, tagR, 3   ; dh = drive/head register here

;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 5306 8C 44 04 26 8B 05
        COPYTO 5306h
        call hitf2
        PADTO 530Ch

;@expect 5321 80 D2 00
        COPYTO 5321h
        adc dx, byte 0
        PADTO 5324h
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 53B8 8C 44 04 26 8B 05
        COPYTO 53B8h
        call hitf2
        PADTO 53BEh

;@expect 53DC 80 D2 00
        COPYTO 53DCh
        adc dx, byte 0
        PADTO 53DFh
;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 5401 B0 01 E6 2C
        COPYTO 5402h
        db MISSMARK
        PADTO 5403h
;@expect 548F B0 01 E6 2C
        COPYTO 5490h
        db MISSMARK
        PADTO 5491h
;@expect 5516 80 D2 00
        COPYTO 5516h
        adc dx, byte 0
        PADTO 5519h
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 558C 8C 44 04 26 8B 05
        COPYTO 558Ch
        call hitf2
        PADTO 5592h

;@expect 55A7 80 D2 00
        COPYTO 55A7h
        adc dx, byte 0
        PADTO 55AAh

;---------------------------------------------------------------- read miss: fetch from the drive
;@expect 566B 8A 1E 02 14 32 FF D1 E3 8B 8F B6 A5 D1 EB A1 FF 13 8B 16 01 14 81 E2 FF 00 F7 F1 89 44 04 8B C2 33 D2 8A 8F 9C 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03
        COPYTO 566Bh
        mov ax, [13FFh]
        mov dx, [1401h]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        call lin2blk
        JPADTO 569Eh

;---------------------------------------------------------------- read miss: block interrupts before the busy test
;@expect 56B3 83 3F 01 75 1E 89 1E E3 13 C7 47 14 08 00 C7 06 E5 13 04 00 E7 0C
        COPYTO 56B3h
        out 0Ch, ax             ; was after the branch, so the list edits ran with interrupts on
        cmp word [bx], byte 1
        db 75h, 1Ch             ; jnz, same target as before
        incbin ORIG, 56B8h, 15
        PADTO 56C9h
;@expect 5709 7E 11
        COPYTO 5709h
        db 7Eh, 0Fh             ; jng: land on the in ax,0Ch that ends the block
        PADTO 570Bh
;@expect 571A E5 0C E9 4F 09
        COPYTO 571Ah
        jmp endmiss             ; was in ax,0Ch, then jmp
        PADTO 571Fh

;---------------------------------------------------------------- F3h, cache on: build tag
;@expect 573D 8A 64 01
        CALLAT 573Dh, tagA, 3   ; was mov ah,[si+1]

;@expect 5897 80 16 74 03 00
        COPYTO 5897h
        adc word [SAVEPOS], byte 0   ; was adc byte [374h],0
        PADTO 589Ch
;@expect 58D1 8A 1E 75 03
        CALLAT 58D1h, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 58D8 39 87 C2 A5 7F 04 89 87 C2 A5
        CALLAT 58D8h, topslot, 10

;@expect 58E2 A1 74 03 25 FC FF
        CALLAT 58E2h, band374, 6

;---------------------------------------------------------------- "same read again" shortcut
;@expect 5A33 8B 3E 50 03 B9 04 00 F3 A7
        COPYTO 5A33h
        call repeat             ; was mov di,[350h] / mov cx,4 / repe cmpsw
        PADTO 5A3Ch

;---------------------------------------------------------------- 2xh read, cache on
;@expect 5A7C 8A 4C 03 8A 6C 04
        COPYTO 5A7Ch
        mov cx, [si+3]          ; LBA bits 0-15
        mov dh, [si+6]          ; LBA bits 24-27 (dl = bits 16-23 follows)
        PADTO 5A82h
;@expect 5ABA 8A 74 01
        CALLAT 5ABAh, tagR, 3

;---------------------------------------------------------------- 2xh, first sector in the cache (touch.inc)
;@expect 5B05 2A ED 8A 4C 02
        COPYTO 5B05h
        call hit1
        PADTO 5B0Ah

;---------------------------------------------------------------- 2xh, next sector in the cache (touch.inc)
;@expect 5C36 8C 44 04 83 C6 10
        COPYTO 5C36h
        call hitn
        PADTO 5C3Ch

;@expect 5C43 80 D2 00
        COPYTO 5C43h
        adc dx, byte 0
        PADTO 5C46h
;@expect 5CCF 80 D2 00
        COPYTO 5CCFh
        adc dx, byte 0
        PADTO 5CD2h

;---------------------------------------------------------------- 3xh write, cache off
;@expect 5D6C 81 64 04 FF 07
        COPYTO 5D6Ch
        JPADTO 5D71h            ; was and word [si+4],7FFh

;---------------------------------------------------------------- 6083h: address of the current command
;@expect 609F 8A 4C 03 8A 6C 04
        COPYTO 609Fh
        mov cx, [si+3]
        mov dh, [si+6]
        PADTO 60A5h
;@expect 60DD 8A 74 01
        CALLAT 60DDh, tagC, 3

;@expect 6277 26 8A 5D 0D
        CALLAT 6277h, drvtag, 4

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
; saved an event in [35Dh]. This code can run inside the event loop, which reads [35Dh] and
; then acts on it: an interrupt in between would handle the same event twice, and the PC
; would get part of one sector and then the next. The main loop handles a saved event and unblocks.
endmiss:
        cmp byte [35Dh], 0
        jne .r
        in ax, 0Ch
.r:     jmp 606Eh

; Dirty-block sweep, turning from upwards to downwards. The upward sweep stops one slot past
; the highest recorded one. If that was the last slot (0FFEh), the downward sweep started at
; 1000h, which is the heads*sectors table, and could queue 03F0h as a dirty block: the card
; then wrote garbage to a wrong address. Start at the last real slot instead.
turn:
        mov word [bx], 0FFh     ; the original code
        cmp word [bx+2], 0FFEh
        jbe .r
        mov word [bx+2], 0FFEh
.r:     ret

; Read command: is it the same as the one before (record at [350h])? Then the same buffers are
; sent again. If the PC sends a command before the last handler has moved to a new record, both
; pointers name the same record. The new command then matched itself, and the PC got the
; previous command's data. ZF = same command.
repeat:
        mov di, [350h]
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
        mov word [bx+0A5C2h], 0FFEh
        ret
.n:     cmp [bx+0A5C2h], ax     ; the original code
        jg .r
        mov [bx+0A5C2h], ax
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
;   DX:AX = LBA (bits 0-27, DH high nibble clear), BX = drive 0-3, SI = block.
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
A_LIST    equ 14D2h
A_MOVE    equ 2334h
A_ALLOC   equ 2109h
%include "../touch.inc"

; used by ahead.inc
RA_RAM    equ 1557h             ; 26 bytes the originals don't use
RA_STATE  equ 0370h             ; main loop state
RA_HOST   equ 036Eh             ; what the PC side is doing
RA_DIR    equ 13EFh             ; which way the PC side's data goes
RA_EV     equ 035Dh             ; events
RA_MODE   equ 1554h             ; cache mode, 3 = off
RA_CMD    equ 13E3h             ; running drive command
RA_BLK    equ 141Ah             ; the two command blocks
RA_BLK2   equ 1436h
RA_HASH   equ 15B6h
RA_RES    equ 14FAh             ; list of buffers set aside for arriving data
RA_SPARE  equ 1504h             ; how many
RA_NEED   equ 1506h             ; how many are promised
RA_KEEP   equ 0336h             ; how many extra to keep
RA_CLEAN  equ 152Eh             ; writes wait when fewer buffers are clean
RA_RETRY  equ 4532h
RA_HOSTEV equ 4D6Ch
RA_CHAN   equ 13E9h             ; selected drive channel
RA_RESET  equ 4029h
RA_XFER   equ 4443h
RA_UNLINK equ 22A0h
RA_INSERT equ 2733h
RA_APPEND equ 2412h
%include "../ahead.inc"

%ifndef FW450
; The cache memory test failed: blink the LED 8 times, pause, repeat. 4.50 has these two instructions
; at 7FDAh. In 4.6 the test grew by 20 bytes, and the reset vector at 7FF0h covers all but the first
; two bytes, so the CPU runs into B9 08 EA / 2C 7C / 00 F8 ... Uses no memory: it can't be trusted here.
ramerr: mov cx, 8
        jmp 1EE6h
%endif

        times 7C00h-($-$$) db 0 ; (negative = stubs overflow the free area)
%assign POS 7C00h

%ifndef FW450
;---------------------------------------------------------------- cache memory test failed
;@expect 7F1C E9 CF 00
        COPYTO 7F1Ch
        jmp near ramerr         ; was jmp 7FEEh, which the reset vector covers
        PADTO 7F1Fh
%endif

        COPYTO 8000h
