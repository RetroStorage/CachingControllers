; LBA28 BIOS for the ATronics VL-CACHE (DTC 2177A), on top of version 1.10. build_at.pl assembles this: the whole 16 KB image.
; Addresses are those of Disassembly\dtc2177_bios_1.10.lst.
;
; With firmware 4.30 or newer it puts in a new INT 13h: 128 GB per drive (AH=41h-48h), 255 heads and 63 sectors for drives over
; 4096 cylinders. With an older firmware everything is as in 1.10, but for one correction.

        cpu     386
        bits    16
        org     0
%define FW      "bios_orig.bin"
%assign POS     0
%macro  AT      2
        incbin  FW, POS, (%1)-POS
  %assign POS   %2
%endmacro
%macro  PAD     0
        times   POS-($-$$) nop
%endmacro

RemapTable      equ 1550h
Print           equ 258Ah
NewLine         equ 0F8Fh
BcdToText       equ 2153h
WaitReady       equ 263Eh

hostC           equ 0A21h               ; cylinders (word), heads, sectors
hostD           equ 0A25h
options         equ 0A29h
fwVersion       equ 0A74h
fwYear          equ 0A76h
state           equ 0A4Eh               ; bit 1: wait for a key at the end
int13Mode       equ 7463h               ; 0 the main board's, 1 ours in the ROM, 2 ours in RAM
TakeChanges     equ 09BAh
CountDisks      equ 06EFh
numText         equ 7F00h               ; free
P_SAVE          equ 2                   ; [bp+..]: 0 = go back to the settings of the EEPROM
P_TABLES        equ 6                   ; segment of the drive tables
P_ZERO          equ 10h
P_PORT          equ 0Ah

; Segment of the drive tables: 0 and 10h the two tables for INT 41h/46h, then:
T_TOT           equ 20h                 ; sectors, 2 dwords
T_PHYS          equ 28h                 ; geometry as the card has it: cylinders (word), heads, sectors; 2 *
T_CODE          equ 30h                 ; INT 13h; 2 KB in all

; ---- Patches ----------------------------------------------------------------
        AT      0017h, 001Dh
        db      "V.1.20"
        ; Whether the settings are kept (not 0) was left to chance without a visit to the setup: the word on the stack wasn't set. With
        ; 0 there, new drives were found and then dropped again: no disks.
        AT      0645h, 0648h
        call    DrivesNew
        AT      064Bh, 064Eh
        call    DrivesSame
        ; Start-up, hot fix of C not initialized: wait for a key, as for D.
        AT      08E5h, 08E8h
        call    WarnC
        AT      1581h, 158Bh
        jmp     Install
        PAD
        AT      1721h, 1724h
        call    SizeNote
        ; Is there a hot fix list? The card's answer was never looked at: C always passed, and D never did.
        AT      1C2Ch, 1C35h
        in      al, dx
        shr     al, 1
        PAD
        AT      1F1Ch, 1F22h
        call    YearText
        PAD
        ; Old INT 13h, write: when it was refused, it took DS off the stack without having put it there, and the PC crashed.
        AT      2937h, 293Bh
        jc      near 2987h
        AT      2941h, 2945h
        jc      near 2987h
        AT      294Bh, 294Fh
        jc      near 2987h

; ---- INT 13h ----------------------------------------------------------------
        AT      2C90h, 2C90h
F_DI            equ 0                   ; stack: PUSHA under ES and DS
F_SI            equ 2
F_BX            equ 8
F_DX            equ 10
F_CX            equ 12
F_AX            equ 14
F_ES            equ 16
F_DS            equ 18
F_FL            equ 24
L_TOT           equ -4                  ; and what the tables say
L_CYL           equ -6
L_HEAD          equ -8                  ; and sectors
L_SPT           equ -7
L_PCYL          equ -10
L_PHEAD         equ -12                 ; and sectors
L_DRIVE         equ -14                 ; 0 or 1

flop:   int     40h
        retf    2
int13:  sti
        cmp     dl, 80h
        jb      flop
        push    ds
        push    es
        pusha
        mov     bp, sp
        cld
        xor     cx, cx
        mov     ds, cx
        mov     ds, [106h]              ; INT 41h: segment of the tables
        mov     bx, dx
        and     bx, 1
        shl     bx, 2
        push    word [bx+T_TOT+2]
        push    word [bx+T_TOT]
        mov     cx, [bx+T_PHYS]
        mov     si, [bx+T_PHYS+2]
        shl     bx, 2
        push    word [bx]
        mov     al, [bx+2]
        mov     ah, [bx+0Eh]
        push    ax
        push    cx
        push    si
        shr     bx, 4
        push    bx
        push    40h
        pop     ds
        mov     al, [bp+F_AX+1]
        mov     si, jt
        sub     dl, 80h
        cmp     dl, 2
        jae     nodrive
        cmp     dl, [75h]
        jae     nodrive
.find:  cmp     al, [cs:si]
        je      call_fn
        add     si, 3
        cmp     si, jt_end
        jb      .find
bad:    mov     ah, 1                   ; not a function we know
        jmp     fin
call_fn: call   [cs:si+1]
fin:    and     byte [bp+F_FL], 0FEh
        mov     [74h], ah
        mov     [bp+F_AX+1], ah
        cmp     ah, 1
        cmc
        adc     byte [bp+F_FL], 0       ; carry with an error
        jmp     out13
nodrive:
        cmp     al, 15h
        je      no15
        cmp     al, 8
        jne     bad
        mov     word [bp+F_CX], 0
        mov     word [bp+F_DX], 0
        mov     ah, 7
        jmp     fin
no15:   mov     word [bp+F_AX], 0
raw:    and     byte [bp+F_FL], 0FEh    ; the function filled in the frame itself
out13:  mov     dx, 3F6h                ; the card's interrupt on again
        mov     al, 8
        out     dx, al
        mov     byte [8Eh], 0
        mov     sp, bp
        popa
        pop     es
        pop     ds
        iret

jt:     db      2
        dw      f_read
        db      42h
        dw      f_xread
        db      3
        dw      f_write
        db      43h
        dw      f_xwrite
        db      8
        dw      f_parm
        db      15h
        dw      f_type
        db      4
        dw      f_ver
        db      44h
        dw      f_xver
        db      41h
        dw      f_xchk
        db      48h
        dw      f_xparm
        db      0
        dw      f_reset
        db      0Dh
        dw      f_reset2
        db      1
        dw      f_stat
        db      10h
        dw      ready
        db      9
        dw      f_ok
        db      0Ch
        dw      f_ok
        db      11h
        dw      f_ok
        db      14h
        dw      f_ok
        db      47h
        dw      f_ok
jt_end:

f_ok:   mov     ah, 0
        ret

f_stat: xor     ax, ax                  ; as the original: status in AL
        xchg    al, [74h]
        mov     [bp+F_AX], ax
skip:   pop     ax                      ; the return to "fin"
        jmp     raw

f_reset:
        int     40h
f_reset2:
        mov     dx, 3F6h
        mov     al, 4
        out     dx, al
        mov     cx, 400h
        loop    $
        mov     al, 8
        out     dx, al
        call    pause                   ; the card needs a moment to notice
        ; falls through

; Waits for the card. Out: AH = 0, or the error with carry
ready:  mov     ah, 40h                 ; not busy, and ready
        jmp     wt
drq:    mov     ah, 9                   ; not busy, and data or an error
wt:     push    bx
        push    cx
        push    si
        mov     dx, 1F7h
        mov     bl, 182                 ; ten seconds in clock ticks,
        mov     si, 2000                ; or this many rounds if the clock is stopped
        xor     cx, cx
.l:     in      al, dx
        or      al, al
        js      .more
        test    al, ah
        jnz     .ok
.more:  loop    .l
        cmp     bh, [6Ch]
        mov     bh, [6Ch]
        je      .same
        dec     bl
        jz      .late
.same:  dec     si
        jnz     .l
.late:  mov     ah, 80h
        stc
        jmp     .x
.ok:    xor     ah, ah
.x:     mov     [8Ch], al
        pop     si
        pop     cx
        pop     bx
        ret

; 2 ms, by the refresh bit; a loop if that doesn't change
pause:  push    cx
        mov     cx, 133
.next:  in      al, 61h
        and     al, 10h
        mov     ah, al
        push    cx
        mov     cx, 100
.wait:  in      al, 61h
        and     al, 10h
        cmp     al, ah
        loope   .wait
        pop     cx
        loop    .next
        pop     cx
        ret

; After a command: status to error code
stat:   call    ready
        jc      stat_x
        mov     ah, 0CCh
        test    al, 20h
        jnz     .err
        shr     al, 1
        mov     ah, 0
        jnc     stat_x
        mov     dx, 1F1h
        in      al, dx
        mov     [8Dh], al
        mov     ah, al
        push    si
        mov     si, errtab
.l:     cs lodsb
        shr     ah, 1
        jc      .got
        cmp     si, errtab+9
        jb      .l
.got:   mov     ah, al
        pop     si
.err:   stc
stat_x: ret
errtab: db      2, 40h, 1, 0BBh, 4, 0BBh, 10h, 0Ah, 0E0h

; CHS from the frame. Out: SI:BX = sector, CL = count, ES:DI = buffer; carry: error in AH
chs:    mov     cx, [bp+F_CX]
        mov     al, [bp+L_HEAD]
        mul     byte [bp+L_SPT]
        mov     bx, ax
        mov     al, cl
        and     al, 3Fh
        jz      bad_arg
        dec     ax
        push    ax
        xchg    ch, cl
        shr     ch, 6                   ; CX = cylinder
        mov     ax, bx
        mul     cx
        mov     bx, ax
        mov     si, dx
        mov     al, [bp+F_DX+1]
        mul     byte [bp+L_SPT]
        pop     dx
        mov     dh, 0
        add     ax, dx
        add     bx, ax
        adc     si, 0
        mov     cl, [bp+F_AX]
        or      cl, cl
        jz      bad_arg
        mov     ax, [bp+F_BX]
        mov     dx, [bp+F_ES]
norm:   mov     di, ax                  ; DX:AX = buffer; at most 64 KB in one go
        and     di, 15
        shr     ax, 4
        add     dx, ax
        mov     es, dx
        cmp     cl, 80h
        jb      .ok
        ja      .far
        or      di, di
        jnz     .far
.ok:    clc
        ret
.far:   mov     ah, 9
        stc
        ret
bad_arg: mov    ah, 1
        stc
        ret

; Packet at the caller's DS:SI. Out as chs
pack:   mov     es, [bp+F_DS]
        mov     di, [bp+F_SI]
        cmp     byte [es:di], 10h
        jb      bad_arg
        mov     cx, [es:di+2]
        jcxz    bad_arg
        or      ch, ch
        jnz     bad_arg
        mov     ax, [es:di+12]
        or      ax, [es:di+14]
        jnz     bad_arg
        mov     bx, [es:di+8]
        mov     si, [es:di+10]
        test    si, 0F000h
        jnz     bad_arg
        mov     ax, [es:di+4]
        mov     dx, [es:di+6]
        jmp     norm

; Sends AL = command, SI:BX = sector, CL = count
send:   mov     ch, al
        mov     ax, bx                  ; past the end of the drive?
        mov     dx, si
        add     al, cl
        adc     ah, 0
        adc     dx, 0
        sub     ax, [bp+L_TOT]
        sbb     dx, [bp+L_TOT+2]
        jc      .in
        or      ax, dx                  ; clears carry
        jz      .in
        mov     ah, 4                   ; no such sector
        stc
        ret
.in:        call    ready
        jc      .x
        mov     dx, 3F6h
        mov     al, 0Ah                 ; no interrupts
        out     dx, al
        mov     dx, 1F1h
        mov     al, 0
        out     dx, al
        inc     dx
        mov     al, cl
        out     dx, al
        inc     dx
        mov     al, bl
        out     dx, al
        inc     dx
        mov     al, bh
        out     dx, al
        inc     dx
        mov     ax, si
        out     dx, al
        inc     dx
        mov     al, [bp+L_DRIVE]
        shl     al, 4
        or      al, 0E0h
        or      al, ah                  ; clears carry
        out     dx, al
        inc     dx
        mov     al, ch
        out     dx, al
.x:     ret

f_xread:
        call    pack
        jmp     f_read.go
f_read: call    chs
.go:    jc      .x
        mov     al, 0B2h                ; the card's read with 32-bit data
        call    send
        jc      .x
        mov     bl, cl
.next:  call    drq
        jc      .x
        test    al, 8
        jz      short_
        mov     dx, 1F0h
        mov     cx, 128
        rep     insd
        dec     bl
        jnz     .next
        jmp     stat
.x:     ret
short_: call    stat                    ; less than asked for is an error, also if the card reports none
        jc      .x
        mov     ah, 20h
        stc
.x:     ret

f_xwrite:
        call    pack
        jmp     f_write.go
f_write:
        call    chs
.go:    jc      .x
        mov     al, 0B3h
        call    send
        jc      .x
        mov     bl, cl
        mov     si, di
.next:  call    drq
        jc      .x
        test    al, 8
        jz      short_
        mov     dx, 1F0h
        mov     cx, 128
        push    ds
        push    es
        pop     ds
        rep     outsd
        pop     ds
        dec     bl
        jnz     .next
        jmp     stat
.x:     ret

f_xver: call    pack
        jmp     f_ver.go
f_ver:  call    chs
.go:    jnc     .on
        cmp     ah, 9                   ; the buffer doesn't matter here
        jne     f_write.x
.on:    mov     al, 40h
        call    send
        jc      f_write.x
        jmp     stat

f_parm: mov     cx, [bp+L_CYL]
        cmp     cx, 1024
        jb      .c
        mov     cx, 1024
.c:     dec     cx                      ; the last one is kept free, as before
        dec     cx
        xchg    cl, ch
        shl     cl, 6
        or      cl, [bp+L_SPT]
        mov     [bp+F_CX], cx
        mov     dh, [bp+L_HEAD]
        dec     dh
        mov     dl, [75h]
        mov     [bp+F_DX], dx
        xor     ax, ax
        mov     [bp+F_AX], ax
        ret

f_type: mov     ax, [bp+L_TOT]
        mov     dx, [bp+L_TOT+2]
        mov     [bp+F_DX], ax
        mov     [bp+F_CX], dx
        mov     word [bp+F_AX], 300h
        jmp     skip

f_xchk: cmp     word [bp+F_BX], 55AAh
        mov     ah, 1
        jne     f_write.x
        mov     word [bp+F_BX], 0AA55h
        mov     word [bp+F_CX], 1       ; read, write, verify, seek, parameters
        mov     word [bp+F_AX], 2100h
        jmp     skip

f_xparm:
        mov     es, [bp+F_DS]
        mov     di, [bp+F_SI]
        cmp     word [es:di], 1Ah
        mov     ah, 1
        jb      f_write.x
        mov     ax, 1Ah
        stosw
        mov     ax, 2                   ; the geometry is valid
        stosw
        mov     ax, [bp+L_PCYL]
        call    .dword
        mov     al, [bp+L_PHEAD]
        call    .byte
        mov     al, [bp+L_PHEAD+1]
        call    .byte
        mov     ax, [bp+L_TOT]
        stosw
        mov     ax, [bp+L_TOT+2]
        call    .dword
        xor     ax, ax
        stosw
        mov     ax, 512
        stosw
        mov     ah, 0
        ret
.byte:  mov     ah, 0
.dword: stosw
        xor     ax, ax
        stosw
        ret
int13_end:
%if int13_end - flop > 800h - T_CODE
  %error INT 13h too long for its 2 KB
%endif

; ---- At the end of POST -----------------------------------------------------
; ES = 0, DS = 6000h, BP = the variables of POST.
Install:
        call    NewCard
        jae     .new
        cmp     word [bp+P_PORT], 1F0h
        je      .old
        ret
.old:   jmp     158Bh
.new:   cmp     word [bp+P_PORT], 1F0h
        jne     .ret
        cmp     byte [es:475h], 0
        je      .ret
        xor     bl, bl                  ; "remapping" of the setup, as before
        test    byte [options], 10h
        jz      .d
        mov     bh, 11h
        xor     si, si
        call    RemapTable
.d:     test    byte [options], 20h
        jz      .mode
        mov     bh, 22h
        mov     si, 10h
        call    RemapTable
.mode:  or      bl, bl
        jnz     .ours
        cmp     byte [int13Mode], 0
        jne     .ours
.ret:   ret

.ours:  push    es
        mov     es, [bp+P_TABLES]
        xor     bx, bx                  ; drive * 4
.drive: mov     ax, [bx+hostC]
        mov     [es:bx+T_PHYS], ax
        mov     cx, [bx+hostC+2]
        mov     [es:bx+T_PHYS+2], cx
        xor     dx, dx
        or      ax, ax
        jz      .store
        call    Total
        jc      .none
        cmp     word [bx+hostC], 4096
        jbe     .store
        call    Big
        jmp     .store
.none:  xor     ax, ax
        xor     dx, dx
.store: mov     [es:bx+T_TOT], ax
        mov     [es:bx+T_TOT+2], dx
        add     bx, 4
        cmp     bx, 8
        jb      .drive

        mov     ax, cs
        cmp     byte [int13Mode], 1
        je      .vector
        mov     si, flop
        mov     di, T_CODE
        mov     cx, int13_end - flop
        cld
        cs rep  movsb
        mov     ax, es
        sub     ax, ((flop - $$) - T_CODE) >> 4
.vector:
        pop     es
        cli
        mov     word [es:4Ch], int13
        mov     [es:4Eh], ax
        sti
        ret

; DX:AX = sectors of the drive BX / 4, from the card's IDENTIFY. Carry = none.
Total:  push    bx
        push    cx
        push    si
        call    WaitReady
        jc      .x
        mov     al, bl
        shl     al, 2
        or      al, 0A0h
        mov     dx, 1F6h
        out     dx, al
        inc     dx
        mov     al, 0ECh
        out     dx, al
        call    WaitReady
        jc      .x
        in      al, dx                  ; DX is still 1F7h
        and     al, 9
        cmp     al, 8
        stc
        jne     .x
        mov     dl, 0F0h
        mov     cx, 60
.skip:  in      ax, dx
        loop    .skip
        in      ax, dx
        mov     bx, ax
        in      ax, dx
        mov     si, ax
        mov     cx, 194
.rest:  in      ax, dx
        loop    .rest
        call    WaitReady
        mov     ax, bx
        mov     dx, si
        clc
.x:     pop     si
        pop     cx
        pop     bx
        ret

; Table for a drive over 4096 cylinders: for programs 255 heads and 63 sectors, then the real geometry. ES:BX*4 = table, DX:AX = sectors.
Big:    pusha
        shl     bx, 2
        mov     cx, 255*63
        div     cx
        cmp     ax, 1024
        jb      .c
        mov     ax, 1024
.c:     mov     [es:bx], ax
        mov     [es:bx+12], ax
        mov     word [es:bx+2], 0A0FFh
        mov     byte [es:bx+4], 63
        mov     si, bx
        shr     si, 2
        mov     ax, [si+hostC]
        mov     [es:bx+9], ax
        mov     al, [si+hostC+2]
        mov     [es:bx+11], al
        mov     byte [es:bx+14], 63
        mov     cx, 15
        xor     ax, ax
.s:     sub     al, [es:bx]
        inc     bx
        loop    .s
        mov     [es:bx], al
        popa
        ret

WarnC:  or      byte [state], 2
        jmp     Print
DrivesNew:
        mov     word [bp+P_SAVE], 1     ; use them, and save them on the card
        jmp     TakeChanges
DrivesSame:
        mov     word [bp+P_SAVE], 0     ; as they are; no need to write the EEPROM
        jmp     CountDisks

; Carry = firmware older than 4.30.
NewCard:
        push    ax
        mov     ah, [fwVersion]
        and     ah, 0Fh
        mov     al, [fwVersion+1]
        cmp     ax, 0430h
        pop     ax
        ret

; List of the drives at start-up, behind C: and D: "  LBA, 125 GB". SI = geometry.
SizeNote:
        call    NewCard
        jb      .end
        cmp     word [bp+P_PORT], 1F0h
        jne     .end
        mov     bx, si
        sub     bx, hostC
        jb      .end
        cmp     word [si], 4096
        jbe     .end
        call    Total
        jc      .end
        push    di
        mov     di, numText + 12
        mov     word [di], ' G'
        mov     word [di+2], 'B'
        shr     dx, 5                   ; GB of 2^30
        mov     ax, dx
        mov     cx, 10
.digit: xor     dx, dx
        div     cx
        add     dl, '0'
        dec     di
        mov     [di], dl
        or      ax, ax
        jnz     .digit
        sub     di, 7
        mov     word [di], '  '
        mov     word [di+2], 'LB'
        mov     word [di+4], 'A,'
        mov     byte [di+6], ' '
        mov     bx, di
        call    Print
        pop     di
.end:   jmp     NewLine

; Main menu: date of the firmware, years below 80 are 20xx. And the line for the BIOS, a fixed text in the firmware (4.10, 1994-JUN-27).
YearText:
        mov     byte [5FE3h], '1'
        mov     word [5FE5h], '20'
        mov     word [5FF2h], '20'
        mov     word [5FF4h], '26'
        mov     word [5FF7h], 'DE'
        mov     byte [5FF9h], 'C'
        mov     word [5FFBh], '23'
        mov     al, [fwYear]
        cmp     al, 80h
        jae     .go
        mov     word [di+10h], '20'
.go:    jmp     BcdToText
free_end:
        times   3700h-($-$$) db 0
  %assign POS   3700h
        AT      4000h, 4000h
