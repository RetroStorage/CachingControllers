; Promise DC4030VL-1 firmware 2.3 (P43205), patched for LBA up to 128 GB.
; Built by ..\build_fw.pl, which writes orig.bin (the original 32 KB code image,
; CS = F800h) next to this file. Every patch below replaces exactly the bytes
; named on its @expect line; the build checks them against the original.
;
; ..\DC4030VL\dc4030vl.asm also builds from this file, with BOARD_VL defined. That
; version is for the older DC4030VL: the 2.3 code with 1.2's board set-up and version.
;
; What changes (the design is explained in ..\..\FW46_CHANGES.md):
;  1. 2.3 had no LBA at all: it kept only the head number from the drive/head register.
;     setdrv now records LBA as bit 2 of the drive byte, and tagS works out the address
;     for both kinds of command (read, write, verify, format).
;  2. Cache tag high word becomes  drive<<12 | LBA bits 16-27  (was drive<<8 | bits 16-23).
;  3. Code that reads the drive out of a tag shifts it down by 4; the dirty-band
;     bookkeeping keeps its old drive<<8 | bits 16-23 key (bands 8 GB apart share a key).
;  4. Commands the card makes on its own (flush, read miss, Promise F2h and F3h with
;     the cache off) use CHS below cylinder 16383 as before, and LBA above it.
;  5. F2h and F3h take LBA bits 24-27 from the drive/head register.
;  6. Cache off: the 11-bit cylinder masks on reads and writes are gone.
;  7. A write that crosses a 128 MB boundary no longer hangs the card (see topslot).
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
HS_TAB    equ 0A5B6h            ; word per drive: heads * sectors per track
SPT_TAB   equ 149Eh             ; byte per drive: sectors per track + 1
SAVEPOS   equ 0374h             ; word: high half of the current request's tag
CHS_LIMIT equ 16383             ; first cylinder that needs LBA

; F2h tells the PC "no data yet, wait for my interrupt" by writing 1F6h. The originals write 01h, but bit 0 is
; also bit 24 of the PC's sector number, so above 8 GB a cache hit can look like a miss. 81h can't be an address:
; bits 4-7 are 0 in an F2h request. Bit 0 stays set for Promise's own driver.
MISSMARK  equ 81h

section .text start=0

%ifdef BOARD_VL
;---------------------------------------------------------------- DC4030VL: board type and version
        COPYTO 0040h
        db 40h, 01h, 02h, 00h, 00h  ; as in 1.2 (2.3 has 41 02 03 00 01)
        PADTO 0045h
%endif

;---------------------------------------------------------------- main loop: read ahead (ahead.inc)
;@expect 021C E5 0C 8B 1E 70 03
        CALLAT 021Ch, raidle, 6

;---------------------------------------------------------------- dirty-band scan
;@expect 03D3 26 3B 45 0C
        CALLAT 03D3h, cmpband, 4
;---------------------------------------------------------------- dirty-block sweep: turn round inside the table
;@expect 0405 C7 07 FF 00 EB 04
        COPYTO 0405h
        call turn               ; was mov word [bx],0FFh
        db 0EBh, 05h            ; jmp short, same target as before
        PADTO 040Bh

;@expect 044B 26 3B 45 0C
        CALLAT 044Bh, cmpband, 4
;@expect 04BD 26 3B 45 0C
        CALLAT 04BDh, cmpband, 4
;@expect 053E 26 3B 45 0C
        CALLAT 053Eh, cmpband, 4

;---------------------------------------------------------------- run walk (5B0h)
;@expect 05D5 80 D2 00
        COPYTO 05D5h
        adc dx, byte 0          ; was adc dl,0
        PADTO 05D8h
;@expect 05EE 26 8A 5D 0D
        CALLAT 05EEh, drvtag, 4
;@expect 05F8 26 8B 5D 0C
        CALLAT 05F8h, bandtag, 4
;@expect 060E 26 8A 5D 0D
        CALLAT 060Eh, drvtag, 4
;@expect 061A 26 8B 5D 0C
        CALLAT 061Ah, bandtag, 4
;@expect 062D 26 8B 5D 0C
        CALLAT 062Dh, bandtag, 4

;---------------------------------------------------------------- 5xh format: address without the sector number
;@expect 116A 8A 5C 01 32 FF 8A 8F 9E 14 32 ED FE C9 89 0E 90 03 D1 E3 8B 9F B6 A5 8A 44 06 32 E4 F7 E1 8B C8 8B 44 04 F7 E3 03 C8 83 D2 00 8A 74 01
        CALLAT 116Ah, tagF, 45  ; no LBA branch here before

;---------------------------------------------------------------- state 0Ah lookup
;@expect 11EF 80 D2 00
        COPYTO 11EFh
        adc dx, byte 0
        PADTO 11F2h

%ifdef BOARD_VL
;---------------------------------------------------------------- DC4030VL: no jumpers to read on port 50h
        COPYTO 13A3h
        xor al, al              ; 1.2 always reports 0 here
        JPADTO 13BDh
%endif

;---------------------------------------------------------------- 2xh read, cache off
;@expect 1469 81 64 04 FF 07
        COPYTO 1469h
        JPADTO 146Eh            ; was and word [si+4],7FFh

;---------------------------------------------------------------- F2h, cache off (state 2Ah)
;@expect 156C 8A 5C 01 32 FF D1 E3 8B 8F B6 A5 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 1A 14 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F 9E 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 156Ch
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 1424h           ; command block (141Ah + 0Ah), as before
        call lin2blk
        JPADTO 15A4h

;---------------------------------------------------------------- F3h, cache off (state 2Ch)
;@expect 181B 8A 5C 01 32 FF D1 E3 8B 8F B6 A5 D1 EB 8B 44 03 8B 54 05 F7 F1 53 BB 1A 14 8D 77 0A 5B 89 44 04 8B C2 33 D2 8A 8F 9E 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03 88 5C 01
        COPYTO 181Bh
        mov bl, [si+1]
        and bx, byte 3
        mov ax, [si+3]
        mov dx, [si+5]
        and dh, 0Fh
        mov si, 1424h
        call lin2blk
        JPADTO 1853h

;---------------------------------------------------------------- read-ahead cancel: drive tests that ignore the LBA flag
;@expect 20C8 80 7C 01 02 7C 32
        COPYTO 20C8h
        test byte [si+1], 2     ; was cmp byte [si+1],2 / jl
        db 74h, 32h             ; jz (tested bit clear)
        PADTO 20CEh

;@expect 2102 80 7C 01 01 74 02
        COPYTO 2102h
        test byte [si+1], 1     ; was cmp byte [si+1],1 / jz
        db 75h, 02h             ; jnz 210Ah
        PADTO 2108h

;---------------------------------------------------------------- take buffers from the clean list (touch.inc)
;@expect 2154 55 83 EC 08
        COPYTO 2154h
        jmp near alloc
        PADTO 2158h

;---------------------------------------------------------------- cache set-up (ahead.inc)
;@expect 21EB B9 00 40 8C D8 8E C0
        CALLAT 21EBh, rainit, 3

;---------------------------------------------------------------- mark dirty
;@expect 25ED 26 8A 5D 0D
        CALLAT 25EDh, drvtag, 4
;@expect 25F7 26 8B 5D 0C
        CALLAT 25F7h, bandtag, 4
;@expect 2887 26 8A 5D 0D
        CALLAT 2887h, drvtag, 4
;@expect 2A1E 26 8A 5D 0D
        CALLAT 2A1Eh, drvtag, 4

;---------------------------------------------------------------- delayed write: tag -> drive command
;@expect 45D8 26 8A 5D 0D 32 FF 88 5C 0B D1 E3 8B 8F B6 A5 D1 EB 26 8B 45 0A 26 8B 55 0C 81 E2 FF 00 F7 F1 89 44 0E 8B C2 33 D2 8A 8F 9E 14 FE C9 32 ED F7 F1 88 44 10 42 88 54 0D
        COPYTO 45D8h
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
        JPADTO 460Fh

;@expect 46A3 26 8A 5D 0D
        CALLAT 46A3h, drvtag, 4
;@expect 46AD 26 8B 5D 0C
        CALLAT 46ADh, bandtag, 4
;@expect 4936 26 8A 5D 0D
        CALLAT 4936h, drvtag, 4
;@expect 4940 26 8B 5D 0C
        CALLAT 4940h, bandtag, 4

;---------------------------------------------------------------- band limits (cached read)
;@expect 4EAB 8A 1E 75 03
        CALLAT 4EABh, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 4EB2 39 87 C2 A5 7F 04 89 87 C2 A5
        CALLAT 4EB2h, topslot, 10

;@expect 4EBC A1 74 03 25 FC FF
        CALLAT 4EBCh, band374, 6

;---------------------------------------------------------------- F2h early match in the interrupt path
;@expect 5015 3A 47 05
        CALLAT 5015h, f2match, 3
;@expect 506A C7 44 06 00 F2
        CALLAT 506Ah, f2keep, 5

;---------------------------------------------------------------- F3h takes buffers from the clean list (touch.inc)
;@expect 50F8 8B 1E D6 14
        COPYTO 50F8h
        call f3take
        PADTO 50FCh

;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 51A7 B0 01 E6 2C
        COPYTO 51A8h
        db MISSMARK
        PADTO 51A9h

;---------------------------------------------------------------- F2h, cache on: build tag
;@expect 51CA 8A 74 01
        CALLAT 51CAh, tagR, 3   ; dh = drive/head register here

;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 524D 8C 44 04 26 8B 05
        COPYTO 524Dh
        call hitf2
        PADTO 5253h

;@expect 5268 80 D2 00
        COPYTO 5268h
        adc dx, byte 0
        PADTO 526Bh
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 52F4 8C 44 04 26 8B 05
        COPYTO 52F4h
        call hitf2
        PADTO 52FAh

;@expect 5318 80 D2 00
        COPYTO 5318h
        adc dx, byte 0
        PADTO 531Bh
;---------------------------------------------------------------- F2h, cache miss: the marker in 1F6h
;@expect 533D B0 01 E6 2C
        COPYTO 533Eh
        db MISSMARK
        PADTO 533Fh
;@expect 53C0 B0 01 E6 2C
        COPYTO 53C1h
        db MISSMARK
        PADTO 53C2h
;@expect 543C 80 D2 00
        COPYTO 543Ch
        adc dx, byte 0
        PADTO 543Fh
;---------------------------------------------------------------- F2h, sector in the cache (touch.inc)
;@expect 54B2 8C 44 04 26 8B 05
        COPYTO 54B2h
        call hitf2
        PADTO 54B8h

;@expect 54CD 80 D2 00
        COPYTO 54CDh
        adc dx, byte 0
        PADTO 54D0h

;---------------------------------------------------------------- read miss: fetch from the drive
;@expect 5588 8A 1E 02 14 32 FF D1 E3 8B 8F B6 A5 D1 EB A1 FF 13 8B 16 01 14 81 E2 FF 00 F7 F1 89 44 04 8B C2 33 D2 8A 8F 9E 14 32 ED FE C9 F7 F1 88 44 06 42 88 54 03
        COPYTO 5588h
        mov ax, [13FFh]
        mov dx, [1401h]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        call lin2blk
        JPADTO 55BBh

;---------------------------------------------------------------- read miss: block interrupts before the busy test
;@expect 55D0 83 3F 01 75 1E 89 1E E3 13 C7 47 14 08 00 C7 06 E5 13 04 00 E7 0C
        COPYTO 55D0h
        out 0Ch, ax             ; was after the branch, so the list edits ran with interrupts on
        cmp word [bx], byte 1
        db 75h, 1Ch             ; jnz, same target as before
        incbin ORIG, 55D5h, 15
        PADTO 55E6h
;@expect 5626 7E 0F
        COPYTO 5626h
        db 7Eh, 0Dh             ; jng: land on the in ax,0Ch that ends the block
        PADTO 5628h
;@expect 5635 E5 0C E9 F8 08
        COPYTO 5635h
        jmp endmiss             ; was in ax,0Ch, then jmp
        PADTO 563Ah

;---------------------------------------------------------------- F3h, cache on: build tag
;@expect 5658 8A 64 01
        CALLAT 5658h, tagA, 3   ; was mov ah,[si+1]

;@expect 57B2 80 16 74 03 00
        COPYTO 57B2h
        adc word [SAVEPOS], byte 0   ; was adc byte [374h],0
        PADTO 57B7h
;@expect 57EC 8A 1E 75 03
        CALLAT 57ECh, drv375, 4
;---------------------------------------------------------------- end of a write: highest dirty slot of this drive
;@expect 57F3 39 87 C2 A5 7F 04 89 87 C2 A5
        CALLAT 57F3h, topslot, 10

;@expect 57FD A1 74 03 25 FC FF
        CALLAT 57FDh, band374, 6

;---------------------------------------------------------------- 2xh read: drive and LBA flag
;@expect 5934 2B DB F6 44 06 10 74 01 43 88 5C 01 80 64 06 0F
        CALLAT 5934h, setdrv, 16

;---------------------------------------------------------------- "same read again" shortcut
;@expect 595D 8B 3E 50 03 B9 04 00 F3 A7
        COPYTO 595Dh
        call repeat             ; was mov di,[350h] / mov cx,4 / repe cmpsw
        PADTO 5966h

;---------------------------------------------------------------- 2xh read, cache on: address
;@expect 599A 8A 5C 01 32 FF 8A 8F 9E 14 FE C9 32 ED D1 E3 8B 9F B6 A5 8A 44 06 32 E4 F7 E1 8B C8 8B 44 04 F7 E3 03 C8 83 D2 00 32 FF 8A 5C 03 FE CB 03 CB 83 D2 00 8A 74 01
        COPYTO 599Ah
        call tagQ
        JPADTO 59CFh

;---------------------------------------------------------------- 2xh, first sector in the cache (touch.inc)
;@expect 5A17 2A ED 8A 4C 02
        COPYTO 5A17h
        call hit1
        PADTO 5A1Ch

;---------------------------------------------------------------- 2xh, next sector in the cache (touch.inc)
;@expect 5B48 8C 44 04 83 C6 10
        COPYTO 5B48h
        call hitn
        PADTO 5B4Eh

;---------------------------------------------------------------- 2xh read, cache on
;@expect 5B55 80 D2 00
        COPYTO 5B55h
        adc dx, byte 0
        PADTO 5B58h
;@expect 5BE1 80 D2 00
        COPYTO 5BE1h
        adc dx, byte 0
        PADTO 5BE4h

;---------------------------------------------------------------- 3xh write: drive and LBA flag
;@expect 5C15 2B DB F6 44 06 10 74 02 FE C3 88 5C 01 80 64 06 0F
        CALLAT 5C15h, setdrv, 17

;---------------------------------------------------------------- 3xh write, cache off
;@expect 5C82 81 64 04 FF 07
        COPYTO 5C82h
        JPADTO 5C87h            ; was and word [si+4],7FFh

;---------------------------------------------------------------- 4xh verify: drive and LBA flag; LBA skips the translated-CHS range check
;@expect 5CCC B3 00 F6 44 06 10 74 02 B3 01 88 5C 01 80 64 06 0F 2A FF
        COPYTO 5CCCh
        call setdrv             ; BX = drive
        test byte [si+1], 4
        jnz $+(5D4Ch-5CD3h)
        JPADTO 5CDFh

;---------------------------------------------------------------- 5xh format: drive and LBA flag
;@expect 5D60 B3 00 F6 44 06 10 74 02 B3 01 88 5C 01 80 64 06 0F
        CALLAT 5D60h, setdrv, 17

;---------------------------------------------------------------- 5F47h: address of the current command
;@expect 5F4B 80 7F 07 20 74 43 80 7F 07 F2 74 3D 8A 5C 01 32 FF 8A 8F 9E 14 FE C9 32 ED D1 E3 8B 9F B6 A5 8A 44 06 32 E4 F7 E1 8B C8 8B 44 04 F7 E3 03 C8 83 D2 00 32 FF 8A 5C 03 FE CB 03 CB 83 D2 00 8A 74 01
        COPYTO 5F4Bh
        call tagS               ; the 20h/F2h test here read [bx+7], not [si+7], and isn't needed
        JPADTO 5F8Ch

;---------------------------------------------------------------- tag -> drive
;@expect 6111 26 8A 5D 0D
        CALLAT 6111h, drvtag, 4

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

; Host 2xh/3xh/4xh/5xh: [si+1] = drive (0/1), plus 4 for LBA; [si+6] = low nibble only.
; 41DDh shifts [si+1] left by 4 into the drive/head register, so the 4 becomes the LBA bit.
; Returns BX = drive.
setdrv: push ax
        xor bx, bx
        mov al, [si+6]
        test al, 10h
        jz .m
        inc bx
.m:     mov [si+1], bl
        test al, 40h
        jz .c
        or byte [si+1], 4
.c:     and al, 0Fh
        mov [si+6], al
        pop ax
        ret

; DX:CX = cache tag of the command block at SI. CF set for LBA; for CHS the sector
; number isn't added yet and CF is clear. Changes AX, BX.
tag0:   mov bl, [si+1]
        and bx, byte 3
        test byte [si+1], 4
        jnz .lba
        mov cl, [bx+SPT_TAB]
        dec cl
        xor ch, ch
        shl bx, 1
        mov bx, [bx+HS_TAB]
        mov al, [si+6]
        xor ah, ah
        mul cx
        mov cx, ax
        mov ax, [si+4]
        mul bx
        add cx, ax
        adc dx, byte 0
        jmp tagC                ; leaves CF clear
.lba:   mov cx, [si+3]
        mov dl, [si+5]
        mov dh, [si+6]
        call tagC
        stc
        ret

; Reads, writes, verifies: the tag with the sector number added.
tagS:   call tag0
        jc .r
        xor bh, bh
        mov bl, [si+3]
        dec bl
        add cx, bx
        adc dx, byte 0
.r:     ret

; The same for a read, and note it for the read-ahead.
tagQ:   call tagS
        jmp ranote

; The same for a read, and note it for the read-ahead.
tagR:   call tagC
        jmp ranote

; Format: also sets [390h] = sectors per track.
tagF:   mov bl, [si+1]
        and bx, byte 3
        mov cl, [bx+SPT_TAB]
        xor ch, ch
        dec cl
        mov [390h], cx
        jmp tag0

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
.r:     jmp 5F32h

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
        or al, 4                ; LBA: 41DDh turns this into bit 6 of drive/head
        mov [si+1], al
.done:  pop bx
        pop ax
        pop dx
        pop cx
        ret

; used by touch.inc
A_LIST    equ 14D4h
A_MOVE    equ 237Fh
A_ALLOC   equ 2154h
%include "../touch.inc"

; used by ahead.inc
RA_RAM    equ 1558h             ; 26 bytes the originals don't use
RA_STATE  equ 0370h             ; main loop state
RA_HOST   equ 036Eh             ; what the PC side is doing
RA_DIR    equ 13EFh             ; which way the PC side's data goes
RA_EV     equ 035Dh             ; events
RA_MODE   equ 1556h             ; cache mode, 3 = off
RA_CMD    equ 13E3h             ; running drive command
RA_BLK    equ 141Ah             ; the two command blocks
RA_BLK2   equ 1436h
RA_HASH   equ 15B6h
RA_RES    equ 14FCh             ; list of buffers set aside for arriving data
RA_SPARE  equ 1506h             ; how many
RA_NEED   equ 1508h             ; how many are promised
RA_KEEP   equ 0336h             ; how many extra to keep
RA_CLEAN  equ 1530h             ; writes wait when fewer buffers are clean
RA_CHAN   equ 13E9h             ; selected drive channel
RA_RETRY  equ 44D4h
RA_HOSTEV equ 4CC0h
RA_RESET  equ 402Ch
RA_RESET2 equ 4104h
RA_XFER   equ 43E5h
RA_UNLINK equ 22EBh
RA_INSERT equ 277Eh
RA_APPEND equ 245Dh
%include "../ahead.inc"

        times 7C00h-($-$$) db 0 ; (negative = stubs overflow the free area)
%assign POS 7C00h

%ifdef BOARD_VL
;---------------------------------------------------------------- DC4030VL: start-up
        COPYTO 7D62h
        cmp dh, 4               ; 1.2 moves BIOS address setting 4 to 7; 2.3 moves setting 1
        PADTO 7D65h
        COPYTO 7D75h
        db 0EBh                 ; jmp: 1.2 doesn't copy jumper bit 5 to output bit 7 of port 50h
        PADTO 7D76h
%endif


        COPYTO 8000h
