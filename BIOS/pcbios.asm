; pcbios.asm - one host BIOS for the Promise caching IDE cards:
;   DC200, DC4030VL, DC4030VL-1, DC4030VL-2, EIDE4030Plus and DC420.
;
; 16 KB option ROM image. It finds out which card it is on (settings block, vendor command
; F0h/10h) and offers the settings that card has. 386 or later. Written from scratch; the
; screens follow the layout of Promise's own setup, V4.44. See DESIGN.md.
;
;   perl build_bios.pl          -> pcbios.bin (ROM) and CACHESET.COM (the setup, from DOS)
;
; The code from 0 to RES_END is what INT 13h needs. "Turbo" copies it to RAM, so it
; must not use anything beyond RES_END, and gets all its data through DS.
;
; Copyright (C) 2026 Douglar. GPL version 2 or later.

        cpu     386
        bits    16
        org     0
section .text

CODESIZE equ    3800h           ; 14 KB with a checksum, as in V4.44; the last 2 KB can't have
WIN     equ     3F80h           ; one: the last 128 bytes of the ROM window are RAM on the card
WSEG    equ     2000h           ; work area at POST, as in V4.44: DS = ES = SS

;------------------------------------------------------------------------------
; The run-time table. Lives in the card's window RAM, or in base memory. INT 13h points
; to its first bytes, a far call, so the handler learns where the table is.
struc TB
.call   resb    5               ; call far i13_entry
.flags  resb    1               ; bit 0: 32-bit data; bits 4-7: no LBA functions, per drive
.old    resd    1               ; the INT 13h we replaced
.base   resw    1               ; 1F0h
.n      resb    1               ; our drives: 80h and up
.delta  resb    1               ; ours - those the PC BIOS had: others move up by this
.total  resb    1               ; all fixed disks
.x      resb    1
.drv    resb    48              ; 4 * DR
.fd0    resb    16              ; INT 41h and 46h drive tables
.fd1    resb    16
endstruc
struc DR
.total  resd    1               ; sectors
.pcyl   resw    1               ; the drive's own geometry
.phead  resb    1               ; bits 0-4 heads; 6-7 the drive's number on the card
.pspt   resb    1
.lcyl   resw    1               ; the geometry INT 13h shows
.lhead  resb    1
.lspt   resb    1
endstruc
DF_32   equ     1

; Caller's registers from BP
F_AX    equ     28
F_CX    equ     24
F_DX    equ     20
F_BX    equ     16
F_SI    equ     4
F_ES    equ     34
F_DS    equ     36
F_FL    equ     48
; Locals below BP
L_LBA   equ     -4
L_BOFF  equ     -6              ; buffer
L_BSEG  equ     -8
L_CNT   equ     -9
L_LEFT  equ     -10
L_OP    equ     -11             ; 0 read, 1 write, 2 verify
L_TC    equ     -12             ; ticks waited / 2
L_TL    equ     -14             ; last tick seen
L_SIZE  equ     14

T_LONG  equ     18*40           ; the card may have to write its cache out first

;------------------------------------------------------------------------------
start:
        db      55h, 0AAh, CODESIZE/512
        jmp     near rom_init   ; +3  called by the PC BIOS
        jmp     near com_init   ; +6  far call from CACHESET.COM
        db      0
        db      'PCBIOS '
s_ver   db      '0.1', 0

;------------------------------------------------------------------------------
; INT 13h. The far call in the table left its own address on the stack.
i13_entry:
        push    bp
        mov     bp, sp          ; +2/+4 table, +6 IP, +8 CS, +10 flags
        push    ds
        mov     ds, [bp+4]
        cmp     dl, 80h
        jb      .chain
        push    ax
        mov     al, dl
        sub     al, 80h
        cmp     al, [TB.n]
        pop     ax
        jb      ours
        cmp     byte [TB.delta], 0
        jne     .moved
.chain: push    eax             ; the old handler goes where the table's address was
        mov     eax, [TB.old]
        mov     [bp+2], eax
        pop     eax
        pop     ds
        pop     bp
        retf

.moved: push    dx              ; a drive of another BIOS, now with a higher number
        push    ax
        push    ds
        sub     dl, [TB.delta]
        push    eax
        mov     eax, [TB.old]
        mov     [bp+2], eax
        pop     eax
        mov     ds, [bp-2]
        pushf
        cli
        call    far [bp+2]
        pushf
        pop     word [bp+10]
        mov     ds, [bp-8]
        cmp     byte [bp-5], 15h
        je      .out            ; DX is part of the answer
        cmp     byte [bp-5], 8
        jne     .dl
        mov     dl, [TB.total]
        jmp     .out
.dl:    mov     dl, [bp-4]
.out:   mov     ds, [bp-2]
        mov     sp, bp
        pop     bp
        add     sp, 4
        iret

ours:   cld
        sti
        push    es
        push    fs
        pushad
        mov     bp, sp
        sub     sp, L_SIZE
        push    40h
        pop     fs
        movzx   bx, dl
        and     bl, 7Fh
        imul    di, bx, DR_size
        add     di, TB.drv
        cmp     ah, 15h
        ja      .ext
        movzx   si, ah
        add     si, si
        call    [cs:si+i13_tab]
        jmp     i13_done
.ext:   mov     al, 10h         ; the LBA functions, unless switched off for this drive
        mov     cl, bl
        shl     al, cl
        test    [TB.flags], al
        jnz     .no
        cmp     ah, 41h
        jb      .no
        cmp     ah, 48h
        ja      .no
        movzx   si, ah
        add     si, si
        call    [cs:si+i13_ext-41h*2]
        jmp     i13_done
.no:    mov     ah, 1
; AH = status
i13_done:
        mov     [fs:74h], ah
        mov     [bp+F_AX+1], ah
        and     byte [bp+F_FL], 0FEh
        or      ah, ah
        jz      i13_exit
        or      byte [bp+F_FL], 1
i13_exit:
        mov     sp, bp
        popad
        pop     fs
        pop     es
        pop     ds
        pop     bp
        add     sp, 4
        iret

i13_tab dw      f_reset, f_status, f_read, f_write, f_verify, f_bad, f_bad, f_bad
        dw      f_params, f_ok, f_bad, f_bad, f_seek, f_reset, f_bad, f_bad
        dw      f_ok, f_ok, f_bad, f_bad, f_ok, f_type
i13_ext dw      x_check, x_read, x_write, x_verify, f_bad, f_bad, x_seek, x_params

f_bad:  mov     ah, 1
        ret
f_ok:   mov     ah, 0
        ret

f_status:
        pop     ax
        mov     ah, [fs:74h]
        mov     byte [fs:74h], 0
        mov     [bp+F_AX+1], ah
        and     byte [bp+F_FL], 0FEh
        or      ah, ah
        jz      i13_exit
        or      byte [bp+F_FL], 1
        jmp     i13_exit

; Don't reset a card that works: it may hold data it hasn't written yet
f_reset:
        mov     dx, [TB.base]
        add     dx, 7
        in      al, dx
        test    al, 88h
        jz      f_ok
        call    t_start
.w:     in      al, dx
        test    al, 88h
        jz      f_ok
        call    tick
        cmp     byte [bp+L_TC], 45
        jb      .w
        add     dx, 1FFh        ; 3F6h
        mov     al, 0Eh
        out     dx, al
        mov     cx, 64
.d:     in      al, dx
        loop    .d
        mov     al, 0Ah
        out     dx, al
        call    nbsy
        jc      f_tmo
        movzx   cx, [TB.n]
        mov     di, TB.drv
.g:     push    cx
        call    set_geom
        pop     cx
        add     di, DR_size
        loop    .g
        ret
f_tmo:  mov     ah, 80h
        ret

f_params:
        pop     ax
        mov     ax, [di+DR.lcyl]
        dec     ax
        mov     ch, al
        mov     cl, ah
        shl     cl, 6
        or      cl, [di+DR.lspt]
        mov     dh, [di+DR.lhead]
        dec     dh
        mov     dl, [TB.total]
        mov     [bp+F_CX], cx
        mov     [bp+F_DX], dx
        mov     word [bp+F_AX], 0
x_exit0:
        mov     byte [fs:74h], 0
        and     byte [bp+F_FL], 0FEh
        jmp     i13_exit

f_type: pop     ax
        movzx   eax, word [di+DR.lcyl]
        movzx   ecx, byte [di+DR.lhead]
        mul     ecx
        mov     cl, [di+DR.lspt]
        mul     ecx
        mov     [bp+F_DX], ax
        shr     eax, 16
        mov     [bp+F_CX], ax
        mov     byte [bp+F_AX+1], 3
        jmp     x_exit0

f_seek: mov     al, 1
        call    chs
        jmp     range

f_verify:
        mov     byte [bp+L_OP], 2
        jmp     f_rw
f_write:
        mov     byte [bp+L_OP], 1
        jmp     f_rw
f_read: mov     byte [bp+L_OP], 0
f_rw:   cmp     al, 80h
        ja      f_bad
        call    chs
        mov     si, [bp+F_BX]
        mov     es, [bp+F_ES]
        jmp     xfer

; Caller's AL, CX, DH -> EAX = sector, CL = count. A bad address doesn't return here.
chs:    or      al, al
        jz      .bad
        mov     bh, cl
        and     bh, 3Fh
        jz      .bad
        cmp     bh, [di+DR.lspt]
        ja      .bad
        cmp     dh, [di+DR.lhead]
        jae     .bad
        mov     bl, al          ; count
        movzx   eax, ch
        mov     ah, cl
        shr     ah, 6
        movzx   ecx, byte [di+DR.lhead]
        push    dx
        mul     ecx
        pop     dx
        mov     cl, dh
        add     eax, ecx
        mov     cl, [di+DR.lspt]
        mul     ecx
        mov     cl, bh
        dec     cx
        add     eax, ecx
        mov     cl, bl
        ret
.bad:   pop     ax
        jmp     f_bad

; EAX + CL past the end of the drive?
range:  movzx   edx, cl
        add     edx, eax
        jc      .no
        cmp     edx, [di+DR.total]
        ja      .no
        mov     ah, 0
        ret
.no:    mov     ah, 4
        ret

;------------------------------------------------------------------------------
; EAX = first sector, CL = count (1-255), ES:SI = buffer, DI = drive. Returns AH = status;
; the caller's AL = sectors done.
xfer:   mov     [bp+L_LBA], eax
        call    range
        or      ah, ah
        jnz     .ret
        mov     [bp+L_CNT], cl
        mov     [bp+L_LEFT], cl
        call    nbsy
        jc      f_tmo
        mov     al, 0F2h
        cmp     byte [bp+L_OP], 1
        jne     .c
        inc     ax
.c:     call    send
        cmp     byte [bp+L_OP], 1
        je      .write

.next:  call    t_start
.poll:  mov     dx, [TB.base]
        add     dx, 7
        in      al, dx
        test    al, 8
        jnz     .drq
        test    al, 80h
        jnz     .wait
        test    al, 1
        jnz     .err
.wait:  call    tick
        jnc     .poll
.tmo:   mov     ah, 80h
.ret:   ret
; 1F2h = the sectors not ready yet. Never read 1F2h three times in a row: that switches the
; card to 32-bit transfers.
.drq:   sub     dx, 5
        in      al, dx
        mov     ah, al
        inc     dx
        in      al, dx
        dec     dx
        in      al, dx
        cmp     al, ah
        jne     .wait
        mov     cl, [bp+L_LEFT]
        sub     cl, al
        jbe     .wait
        mov     [bp+L_LEFT], al
        cmp     byte [bp+L_OP], 2
        je      .skip
        call    in_n
        jmp     .more
.skip:  call    skip_n
.more:  cmp     byte [bp+L_LEFT], 0
        jne     .next
.end:   call    nbsy
        jc      .tmo
        test    al, 1
        jnz     .err
        mov     ah, 0
        ret
.err:   mov     ah, [bp+L_CNT]
        sub     ah, [bp+L_LEFT]
        mov     [bp+F_AX], ah
        jmp     errcode

; Write: all but the last 4 sectors, wait for 1F2h = 0, then the last 4, as V4.44 does
.write: call    t_start
.w1:    in      al, dx
        test    al, 80h
        jnz     .w2
        test    al, 1
        jnz     .werr
        and     al, 58h
        cmp     al, 58h
        je      .go
.w2:    call    tick
        jnc     .w1
        jmp     .tmo
.go:    mov     cl, [bp+L_CNT]
        sub     cl, 4
        jbe     .last
        call    out_n
        call    t_start
        mov     dx, [TB.base]
        add     dx, 2
.w3:    in      al, dx
        or      al, al
        jz      .four
        inc     dx
        in      al, dx
        dec     dx
        call    tick
        jnc     .w3
        jmp     .tmo
.four:  mov     cl, 0
.last:  add     cl, 4
        call    out_n
        mov     dx, [TB.base]
        add     dx, 206h
        in      al, dx
        jmp     .end
.werr:  mov     byte [bp+F_AX], 0
        jmp     errcode

; AL = command
send:   push    ax
        mov     dx, [TB.base]
        add     dx, 206h
        mov     al, 0Ah         ; no interrupts: we poll
        out     dx, al
        sub     dx, 205h
        mov     al, [di+DR.phead]
        shr     al, 6
        out     dx, al          ; 1F1h: drive number
        inc     dx
        mov     al, [bp+L_CNT]
        out     dx, al
        mov     eax, [bp+L_LBA]
        mov     cx, 3
.b:     inc     dx
        out     dx, al
        shr     eax, 8
        loop    .b
        inc     dx
        and     al, 0Fh
        out     dx, al
        inc     dx
        pop     ax
        out     dx, al
        mov     [bp+L_BOFF], si
        mov     [bp+L_BSEG], es
        test    byte [TB.flags], DF_32
        jz      .r
        sub     dx, 5
        cli                     ; three reads in a row: 32-bit data for this command
        in      al, dx
        in      al, dx
        in      al, dx
        sti
        add     dx, 5
.r:     ret

; Next piece of up to 8 sectors out of CL: AX = words. Moves SEG:OFF in BX:SI on if the
; piece would cross a 64 KB offset (and only then: buffers in the HMA can't be moved on).
piece:  mov     al, cl
        cmp     al, 8
        jbe     .a
        mov     al, 8
.a:     sub     cl, al
        mov     ah, al
        mov     al, 0           ; words = sectors * 256
        mov     dx, ax
        add     dx, dx
        dec     dx
        add     dx, si
        jnc     .b
        mov     dx, si
        shr     dx, 4
        add     bx, dx
        and     si, 15
.b:     mov     dx, [TB.base]
        ret

in_n:   mov     si, [bp+L_BOFF]
        mov     bx, [bp+L_BSEG]
.p:     call    piece
        push    cx
        mov     cx, ax
        mov     es, bx
        mov     di, si
        test    byte [TB.flags], DF_32
        jz      .w
        shr     cx, 1
        rep     insd
        jmp     .n
.w:     rep     insw
.n:     mov     si, di
        call    wrap
        pop     cx
        or      cl, cl
        jnz     .p
        mov     [bp+L_BOFF], si
        mov     [bp+L_BSEG], bx
        ret

; The offset has just reached 64 KB: go on in the next segment
wrap:   or      si, si
        jnz     .r
        add     bx, 1000h
.r:     ret

skip_n: mov     ch, cl
        mov     cl, 0           ; words
        mov     dx, [TB.base]
        test    byte [TB.flags], DF_32
        jz      .w
        shr     cx, 1
.d:     in      eax, dx
        loop    .d
        ret
.w:     in      ax, dx
        loop    .w
        ret

out_n:  mov     si, [bp+L_BOFF]
        mov     bx, [bp+L_BSEG]
.p:     call    piece
        push    cx
        mov     cx, ax
        mov     al, [TB.flags]
        push    ds
        mov     ds, bx
        test    al, DF_32
        jz      .w
        shr     cx, 1
        rep     outsd
        jmp     .n
.w:     rep     outsw
.n:     pop     ds
        call    wrap
        pop     cx
        or      cl, cl
        jnz     .p
        mov     [bp+L_BOFF], si
        mov     [bp+L_BSEG], bx
        ret

; Status in AL -> AH = INT 13h status. Only status bit 0 means an error: bit 5 stays set on an
; idle card after any refused command, such as a question about a drive that isn't there.
errcode:
        mov     [fs:8Ch], al
        mov     ah, 20h
        mov     dx, [TB.base]
        inc     dx
        in      al, dx
        mov     [fs:8Dh], al
        mov     bx, -1
.n:     inc     bx
        cmp     bx, 8
        je      .r
        shl     al, 1
        jnc     .n
        mov     ah, [cs:bx+err_tab]
.r:     ret
err_tab db      0Ah, 10h, 20h, 04h, 20h, 01h, 40h, 02h  ; error bits 7..0

t_start:
        mov     byte [bp+L_TC], 0
        push    word [fs:6Ch]
        pop     word [bp+L_TL]
        ret
; CF when the wait is over. Counts changes of the tick, so midnight doesn't matter.
tick:   push    ax
        mov     ax, [fs:6Ch]
        cmp     ax, [bp+L_TL]
        je      .no
        mov     [bp+L_TL], ax
        test    al, 3
        jnz     .no
        inc     byte [bp+L_TC]
        cmp     byte [bp+L_TC], T_LONG/4
        jb      .no
        pop     ax
        stc
        ret
.no:    pop     ax
        clc
        ret

; Wait until the card isn't busy: AL = status, DX = 1F7h, CF = timeout
nbsy:   mov     dx, [TB.base]
        add     dx, 7
        in      al, dx
        test    al, 80h
        jz      .r              ; CF clear
        call    t_start
.l:     in      al, dx
        test    al, 80h
        jz      .r
        call    tick
        jnc     .l
.r:     ret

; Vendor command F9h: tell the card the drive's own geometry
set_geom:
        call    nbsy
        jc      f_tmo
        sub     dx, 6
        mov     al, [di+DR.phead]
        shr     al, 6
        out     dx, al
        inc     dx
        mov     al, [di+DR.pspt]
        out     dx, al
        inc     dx
        mov     al, 0
        out     dx, al
        inc     dx
        mov     al, [di+DR.pcyl]
        out     dx, al
        inc     dx
        mov     al, [di+DR.pcyl+1]
        out     dx, al
        inc     dx
        mov     al, [di+DR.phead]
        and     al, 1Fh
        dec     al
        out     dx, al
        inc     dx
        mov     al, 0F9h
        out     dx, al
        call    nbsy
        jc      f_tmo
        test    al, 1
        jnz     errcode
        mov     ah, 0
        ret

;------------------------------------------------------------------------------
; The LBA functions, 41h-48h. DS:SI = the caller's packet.
x_check:
        cmp     word [bp+F_BX], 55AAh
        jne     f_bad
        pop     ax
        mov     word [bp+F_BX], 0AA55h
        mov     word [bp+F_CX], 1
        mov     byte [bp+F_AX+1], 1     ; EDD 1.x
        jmp     x_exit0

x_verify:
        mov     byte [bp+L_OP], 2
        jmp     x_rw
x_write:
        mov     byte [bp+L_OP], 1
        jmp     x_rw
x_read: mov     byte [bp+L_OP], 0
x_rw:   mov     byte [bp+F_AX], 0
        call    packet
        call    xfer
        or      ah, ah
        jz      .r
        mov     al, [bp+F_AX]   ; sectors done, back to the packet
        push    ds
        mov     ds, [bp+F_DS]
        mov     si, [bp+F_SI]
        mov     [si+2], al
        pop     ds
.r:     ret

x_seek: call    packet
        jmp     range

; -> EAX, CL, ES:SI
packet: push    ds
        mov     ds, [bp+F_DS]
        mov     si, [bp+F_SI]
        cmp     byte [si], 10h
        jb      .bad
        mov     cx, [si+2]
        cmp     cx, 127
        ja      .bad
        jcxz    .none
        cmp     dword [si+12], 0
        jne     .far
        mov     eax, [si+8]
        les     si, [si+4]
        pop     ds
        ret
.bad:   mov     ah, 1
        jmp     .q
.none:  mov     ah, 0
        jmp     .q
.far:   mov     ah, 4
.q:     pop     ds
        pop     bx              ; back to INT 13h's end
        ret

x_params:
        mov     es, [bp+F_DS]
        mov     si, [bp+F_SI]
        cmp     word [es:si], 1Ah
        jb      f_bad
        mov     word [es:si], 1Ah
        mov     word [es:si+2], 0
        mov     eax, [di+DR.total]
        mov     [es:si+16], eax
        cmp     eax, 16383*16*63
        ja      .big
        mov     word [es:si+2], 2       ; the geometry means something
.big:   movzx   eax, word [di+DR.pcyl]
        mov     [es:si+4], eax
        movzx   eax, byte [di+DR.phead]
        and     al, 1Fh
        mov     [es:si+8], eax
        movzx   eax, byte [di+DR.pspt]
        mov     [es:si+12], eax
        xor     eax, eax
        mov     [es:si+20], eax
        mov     word [es:si+24], 512
        jmp     f_ok

        align   16
RES_END:
RES_SIZE equ     RES_END-start

;==============================================================================
; POST and setup. DS = ES = SS = work area, FS = 40h, strings in CS.
struc W
.cfg    resb    512             ; settings block, as the card sent it
.id     resb    512             ; IDENTIFY, or the block to write
.i      resb    4*64            ; per drive, struc I
.tb     resb    128             ; the table, before it goes to its place
.base   resw    1
.sec    resb    1               ; 1: card at 170h
.type   resb    1               ; board type
.dos    resb    1               ; 1: called from CACHESET.COM
.lbafw  resb    1               ; patched firmware
.w32    resb    1
.kb     resw    1               ; cache size
.items  resw    1               ; settings this card has
.f2     resb    1
.eeok   resb    1
.set    resb    10              ; the settings, in the order of the items (S_*)
.old    resb    10
.dirty  resb    1
.cur    resb    1
.n      resb    1
.tl     resw    1
.tn     resw    1
.vid    resw    1
.name   resw    1
.cand   resw    1               ; base of a card that isn't the one this ROM is on
.sum    resw    1
; the transfer rate test
.rlba   resd    1               ; next sector
.rdone  resd    1               ; sectors read
.rstep  resd    1               ; 0: the same sectors every time
.rt     resw    1               ; tick it started at
.rcnt   resb    1               ; sectors a read
.rmode  resb    1               ; the cache mode to go back to
endstruc
struc I                         ; 64 bytes a drive
.there  resb    1
.lba    resb    1               ; the drive takes LBA
.d      resb    DR_size
.trans  resb    1               ; 1: translated geometry
.pio    resb    1               ; fastest PIO mode the drive lists, + 1 (0: it doesn't say)
.model  resb    40
.chs    resd    1               ; sectors by CHS
.fw     resb    4
endstruc
S_MODE  equ     0               ; 0 Turbo, 1 Fast, 2 off
S_HAND  equ     1               ; 0 PC BIOS, 1 this BIOS, 2 this BIOS in RAM
S_IRQ   equ     2
S_SPEED equ     3
S_ADDR  equ     4
S_W32   equ     5               ; 0 auto, 1 16-bit only
S_LBA   equ     6               ; 4 drives: 0 auto, 1 off
PREF    equ     40              ; our own words in the EEPROM: V4.44 uses the first 33. Word 41:
                                ; bits 0, 2, 4, 6 LBA off per drive, bit 8 16-bit only
PREFSIG equ     4C42h

rom_init:
        pushf
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    ds
        push    es
        cld
        ; 386 or later?
        pushf
        pop     ax
        or      ah, 70h
        push    ax
        popf
        pushf
        pop     ax
        test    ah, 70h
        jz      .old
        and     ah, 0F0h
        cmp     ah, 0F0h
        je      .old
        push    ds
        push    es
        push    fs
        push    gs
        pushad
        mov     bx, ss
        mov     ax, WSEG
        mov     cx, sp
        mov     ss, ax
        mov     sp, 0FFF0h
        push    cx
        push    bx
        sti
        xor     bx, bx
        call    post
        cli
        pop     bx
        pop     cx
        mov     ss, bx
        mov     sp, cx
        popad
        pop     gs
        pop     fs
        pop     es
        pop     ds
        jmp     .out
.old:   mov     si, m_386
        call    print
.out:   pop     es
        pop     ds
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        popf
        retf

; From CACHESET.COM: ES = a free 64 KB, AL = 0 setup, 1-3 only set the cache mode.
; Returns AL = 0 done, 1 no card, 2 the card refused.
com_init:
        push    ds
        push    es
        push    fs
        push    gs
        pushad
        mov     bx, ss
        mov     cx, sp
        mov     dx, es
        mov     ss, dx
        mov     sp, 0FFF0h
        push    cx
        push    bx
        mov     bl, 1
        mov     bh, al
        mov     ax, dx
        call    post
        pop     bx
        pop     cx
        mov     ss, bx
        mov     sp, cx
        mov     bp, sp
        mov     [bp+28], al
        popad
        pop     gs
        pop     fs
        pop     es
        pop     ds
        retf

; BL = 1: from DOS, BH = mode
post:   mov     ds, ax
        mov     es, ax
        push    40h
        pop     fs
        cld
        push    bx
        xor     di, di
        mov     cx, W_size/2+1
        xor     ax, ax
        rep     stosw
        pop     bx
        mov     [W.dos], bl
        push    bx
        mov     si, m_hello
        cmp     bh, 0
        jne     .quiet
        call    print
.quiet: call    find_card
        pop     bx
        jnc     .found
        mov     si, m_none
        call    print
        mov     al, 1
        ret
.found: cmp     byte [W.dos], 0
        je      .rom
        or      bh, bh
        jz      .full
        mov     cl, bh          ; just the mode
        call    set_mode
        mov     al, 0
        jnc     .r1
        mov     al, 2
.r1:    ret
.full:  call    settings
        test    byte [W.items], 10h     ; no EEPROM: from DOS, only the cache mode can be set
        jnz     .hw
        and     word [W.items], 3C1h    ; (and the drives shown)
.hw:
        call    drives
        call    geometry
        call    setup
        mov     al, 0
        ret

.rom:   call    banner
        call    memtest
        call    settings
        call    width
        call    say_w32
        call    drives
        call    geometry
        call    show_drives
        call    ask_f2
        cmp     byte [W.f2], 0
        je      .go
        call    setup
.go:    call    apply
        call    install
        mov     al, 0
        ret

;------------------------------------------------------------------------------
; Ticks: AX = how many. CF from tcheck when they are over.
tset:   mov     [W.tn], ax
        mov     ax, [fs:6Ch]
        mov     [W.tl], ax
        ret
tcheck: push    ax
        mov     ax, [fs:6Ch]
        cmp     ax, [W.tl]
        je      .no
        mov     [W.tl], ax
        dec     word [W.tn]
        jg      .no
        pop     ax
        stc
        ret
.no:    pop     ax
        clc
        ret

; Wait for not busy, AX ticks at most: CF = still busy. AL = status
busy:   call    tset
        mov     dx, [W.base]
        add     dx, 7
.l:     in      al, dx
        test    al, 80h
        jz      .r
        call    tcheck
        jnc     .l
.r:     ret

; Vendor command F0h: AH = function, AL = 1F1h, CL = 1F2h. CF = refused or no answer.
vsend:  push    ax
        mov     ax, 18*40
        call    busy
        pop     ax
        jc      .r
        push    ax
        add     dx, 1FFh
        mov     al, 0Ah
        out     dx, al
        sub     dx, 205h
        pop     ax
        out     dx, al
        inc     dx
        mov     al, cl
        out     dx, al
        inc     dx
        mov     al, 0F3h
        out     dx, al
        inc     dx
        mov     al, 0
        out     dx, al
        inc     dx
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        inc     dx
        mov     al, 0F0h
        out     dx, al
        clc
.r:     ret

vendor: call    vsend
        jc      vret
; The answer: 1F3h = 50h yes, 70h no
vans:   mov     ax, 18*10
        call    tset
        mov     dx, [W.base]
        add     dx, 3
.l:     in      al, dx
        cmp     al, 50h
        je      .yes
        cmp     al, 70h
        je      .no
        add     dx, 4
        in      al, dx
        sub     dx, 4
        and     al, 81h         ; an ordinary drive refuses the command
        cmp     al, 1
        je      .no
        call    tcheck
        jnc     .l
.no:    stc
        ret
.yes:   mov     ax, 18*5                ; the card is done when it drops "busy": the other registers
        call    busy                    ; may be a moment later than this one
        mov     dx, [W.base]
        inc     dx                      ; (keeps the carry flag)
        inc     dx
        inc     dx
vret:   ret

; Vendor command with a sector to read, to DS:DI
vread:  push    di
        call    vendor
        pop     di
        jc      vret
; Wait for the data, then read it
vdata:  mov     ax, 18*2
        call    tset
        mov     dx, [W.base]
        add     dx, 7
.l:     in      al, dx
        and     al, 88h
        cmp     al, 8
        je      .ready
        call    tcheck
        jnc     .l
        ret
.ready: mov     ax, 2           ; V4.44 gives the card time here too
        call    tset
.w:     call    tcheck
        jnc     .w
        mov     dx, [W.base]
        mov     cx, 256
        rep     insw
        clc
        ret

; CL = 1 write-back, 2 write-through, 3 off
set_mode:
        mov     ax, 1300h
        jmp     vendor

;------------------------------------------------------------------------------
; Look for the card at 1F0h and 170h. With two, take the one this ROM sits on.
find_card:
        mov     word [W.base], 1F0h
        call    .try
        jc      .second
        call    .mine
        je      .got
        mov     word [W.cand], 1F0h
.second:
        mov     word [W.base], 170h
        call    .try
        jc      .other
        call    .mine
        je      .got
        cmp     word [W.cand], 0
        je      .got
.other: mov     ax, [W.cand]
        cmp     ax, 1
        jc      vret
        mov     [W.base], ax
        call    .try
        jc      vret
.got:   cmp     word [W.base], 170h
        sete    [W.sec]
        mov     al, [W.cfg]
        mov     [W.type], al
        cmp     byte [W.cfg+1], 'L'     ; our mark in the patched firmware
        sete    [W.lbafw]
        mov     ax, [W.cfg+8]
        mov     [W.kb], ax
        mov     bx, cards
.t:     mov     al, [cs:bx]
        or      al, al
        jz      .n
        cmp     al, [W.type]
        je      .n
        add     bx, 5
        jmp     .t
.n:     mov     ax, [cs:bx+1]
        mov     [W.items], ax
        mov     ax, [cs:bx+3]
        mov     [W.name], ax
        cmp     byte [W.type], 43h      ; one board type, two cards: V4.44 goes by this strap
        jne     .ok
        test    byte [W.cfg+11], 1
        jz      .ok
        mov     word [W.name], n_4030p
.ok:    clc
        ret
.try:   mov     dx, [W.base]
        add     dx, 7
        in      al, dx
        cmp     al, 0FFh
        stc
        je      .tr
        mov     ax, 18*8
        call    busy
        jc      .tr
; Have the cache written out first. While the card is still doing that, reading the settings can
; make it lose the sectors it has not written yet and hang at its next flush (firmware fault, in
; Promise's own too). A full cache can take longer than "vendor" waits.
        mov     cl, 0
        mov     ax, 1100h
        call    vendor
        mov     ax, 18*60
        call    busy
        jc      .tr
        sub     dx, 4
        in      al, dx
        cmp     al, 50h
        je      .fl
        cmp     al, 70h                 ; neither answer: an ordinary drive
        stc
        jne     .tr
.fl:
        mov     di, W.cfg
        mov     cl, 1
        mov     ax, 1000h
        call    vread
        jc      .tr
        cmp     word [W.cfg+12], 'TP'
        je      .tr
        stc
.tr:    ret
; ZF: the card's ROM address is this ROM's
.mine:  cmp     byte [W.cfg], 45h       ; the DC420 has no ROM
        je      .tr
        cmp     byte [W.dos], 0
        jne     .any
        mov     al, [W.cfg+14+1]
        call    acode
        movzx   bx, al
        shl     bx, 10                  ; 2..7 -> C800h..DC00h
        add     bx, 0C000h
        mov     ax, cs
        cmp     ax, bx
        ret
.any:   cmp     al, al
        ret

; ROM address code <-> 0..7, meaning C0000h + 4000h each (the card uses 2..7). They are the same on
; every card but the DC4030VL, which has the three bits in reverse order (its BIOS 1.2, table at 8EAh).
acode:  and     al, 7
        cmp     byte [W.cfg], 40h
        jne     .r
        test    al, 5                   ; bit 0 and bit 2 differ: swap them
        jpe     .r
        xor     al, 5
.r:     ret

; type, settings (bit = S_*), name
cards:  db      20h
        dw      3D3h, n_200
        db      40h
        dw      3F3h, n_vl
        db      41h
        dw      3F3h, n_vl1
        db      43h
        dw      3FFh, n_vl2
        db      45h
        dw      3E3h, n_420
        db      0
        dw      3C1h, n_unk
n_200   db      'DC200', 0
n_vl    db      'DC4030VL', 0
n_vl1   db      'DC4030VL-1', 0
n_vl2   db      'DC4030VL-2', 0
n_4030p db      'EIDE4030Plus', 0
n_420   db      'DC420', 0
n_unk   db      'Unknown card', 0

;------------------------------------------------------------------------------
banner: mov     si, m_pri
        cmp     byte [W.sec], 0
        je      .a
        mov     si, m_sec
.a:     call    print
        mov     si, [W.name]
        call    print
        mov     si, m_fw
        call    print
        mov     al, [W.cfg+3]
        call    dig
        mov     al, '.'
        call    putc
        mov     al, [W.cfg+4]
        call    dig
        cmp     byte [W.lbafw], 0
        mov     si, m_lba
        jne     .p
        mov     si, m_nolba
.p:     jmp     print
dig:    add     al, '0'
putc:   push    ax
        push    bx
        mov     ah, 0Eh
        mov     bx, 7
        int     10h
        pop     bx
        pop     ax
        ret
print:  cs lodsb
        or      al, al
        jz      .r
        call    putc
        jmp     print
.r:     ret

; EAX, right-aligned in CL places, to the DOS-style output
pnum:   push    di
        mov     di, W.id+500
        call    num
        mov     si, W.id+500
.l:     mov     al, [si]
        inc     si
        call    putc
        dec     cl
        jnz     .l
        pop     di
        ret
; EAX -> CL characters at DS:DI
num:    pushad
        movzx   cx, cl
        add     di, cx
        mov     ebx, 10
.d:     xor     edx, edx
        div     ebx
        add     dl, '0'
        dec     di
        mov     [di], dl
        dec     cx
        jz      .x
        or      eax, eax
        jnz     .d
.s:     dec     di
        mov     byte [di], ' '
        loop    .s
.x:     popad
        ret

; Cache memory test, 64 KB a step, from 512 KB on (the card tests the rest itself)
memtest:
        mov     cl, 80h
        mov     ax, 0400h
        call    vendor
        jc      .fail
        cmp     word [fs:72h], 1234h    ; warm start
        je      .r
        mov     si, m_mem
        call    print
        mov     ax, [W.kb]
        shr     ax, 6
        mov     bh, al                  ; blocks
        mov     bl, 8
.n:     cmp     bl, bh
        jae     .done
        mov     cl, bl
        mov     ax, 0500h
        call    vsend
        jc      .fail
        mov     ax, 18*5                ; this one answers with the status only
        call    busy
        jc      .fail
        test    al, 1
        jnz     .fail
        inc     bl
        movzx   eax, bl
        shl     ax, 6
        push    bx
        mov     cl, 6
        call    pnum
        mov     al, 'K'
        call    putc
        mov     cx, 7
.b:     mov     al, 8
        call    putc
        loop    .b
        pop     bx
        call    key
        jnz     .done
        jmp     .n
.done:  movzx   eax, word [W.kb]
        mov     cl, 6
        call    pnum
        mov     si, m_k
        jmp     print
.fail:  mov     si, m_memf
        jmp     print
.r:     ret

; Key waiting? NZ and AX = it. Remembers F2.
key:    mov     ah, 1
        int     16h
        jz      .r
        mov     ah, 0
        int     16h
        cmp     ah, 3Ch
        jne     .n
        mov     byte [W.f2], 1
.n:     or      ax, ax
.r:     ret

;------------------------------------------------------------------------------
; Settings from the EEPROM words the card sent (from +0Eh), or defaults
settings:
        mov     byte [W.set+S_HAND], 1
        mov     cl, 0                   ; ask the card for its mode
        call    set_mode
        jc      .m
        mov     dx, [W.base]
        add     dx, 2
        in      al, dx
        dec     al
        cmp     al, 2
        ja      .m
        mov     [W.set+S_MODE], al
.m:     test    byte [W.items], 10h     ; no ROM address: no EEPROM
        jz      .r
        mov     si, W.cfg+14
        call    eesum
        add     bx, [W.cfg+14+126]
        or      bl, bl
        jnz     .bad
; The card puts the ROM address it uses now in the high byte of the first word. After a new one
; is saved, that stays the old one until a hardware reset. The sum is then off by the difference.
        mov     al, [W.cfg+15]
        sub     al, bh
        cmp     al, 8
        jae     .bad
        mov     [W.cfg+15], al
        jmp     .good
.bad:   mov     al, [W.cfg+15]
        cmp     al, 8
        jb      .badok
        mov     byte [W.cfg+15], 0
.badok:
        mov     si, m_ee
        call    print
        mov     byte [W.set+S_MODE], 1  ; write-through until someone chooses
        mov     al, [W.cfg+15]
        jmp     .addr
.good:  mov     byte [W.eeok], 1
        mov     ax, [W.cfg+14]
        mov     bl, al
        and     bl, 3
        cmp     bl, 3
        je      .h
        mov     [W.set+S_HAND], bl
.h:     mov     bl, al
        shr     bl, 2
        and     bl, 3
        mov     [W.set+S_IRQ], bl
        mov     bl, al
        shr     bl, 4
        and     bl, 3
        jz      .c
        dec     bx
        mov     [W.set+S_MODE], bl
.c:     shr     al, 6
        and     al, 1
        mov     [W.set+S_SPEED], al
        mov     al, ah
        cmp     word [W.cfg+14+PREF*2], PREFSIG
        jne     .addr
        mov     bl, [W.cfg+14+PREF*2+2]
        mov     di, W.set+S_LBA
        mov     cx, 4
.l:     mov     bh, bl
        and     bh, 1
        mov     [di], bh
        inc     di
        shr     bl, 2
        loop    .l
        mov     bl, [W.cfg+14+PREF*2+3]
        and     bl, 1
        mov     [W.set+S_W32], bl
.addr:  and     al, 7
        call    acode
        sub     al, 2
        jnc     .as
        mov     al, 4                   ; 0 and 1 mean D8000h to the DC4030VL-2
        cmp     byte [W.cfg], 40h
        jne     .as
        inc     ax                      ; its two unused codes (0 and 4) mean DC000h to the DC4030VL
.as:    mov     [W.set+S_ADDR], al
.r:     ret

; BX = sum of the first 33 words at SI
eesum:  xor     bx, bx
        mov     cx, 33
.l:     lodsw
        add     bx, ax
        loop    .l
        ret

; Save. The card checks nothing but answers with the checksum word.
save:   test    byte [W.items], 10h
        jz      vret
        mov     si, W.cfg+14            ; keep what we don't know
        mov     di, W.id
        mov     cx, 64
        rep     movsw
        xor     ax, ax
        mov     cx, 256-64
        rep     stosw
        mov     al, [W.set+S_ADDR]
        add     al, 2
        call    acode
        mov     ah, al
        mov     al, [W.set+S_MODE]
        inc     al
        shl     al, 2
        or      al, [W.set+S_IRQ]
        shl     al, 2
        or      al, [W.set+S_HAND]
        mov     bl, [W.set+S_SPEED]
        shl     bl, 6
        or      al, bl
        mov     [W.id], ax
        cmp     byte [W.eeok], 0
        jne     .keep
        mov     di, W.id+2              ; it held nonsense
        mov     cx, 62
        xor     ax, ax
        rep     stosw
        mov     di, W.id+2              ; Promise's BIOSes keep the drives' geometry here
        mov     si, W.i+I.d
        mov     cx, 4
.d:     mov     ax, [si+DR.pcyl]
        mov     bl, [si+DR.phead]
        and     bl, 1Fh
        mov     bh, [si+DR.pspt]
        mov     [di], ax
        mov     [di+2], bx
        mov     [di+16], ax
        mov     [di+18], bx
        add     di, 4
        add     si, I_size
        loop    .d
.keep:  mov     word [W.id+PREF*2], PREFSIG
        xor     al, al
        mov     bx, 3
.p:     shl     al, 2
        or      al, [bx+W.set+S_LBA]
        dec     bx
        jns     .p
        mov     ah, [W.set+S_W32]
        mov     [W.id+PREF*2+2], ax
        mov     si, W.id
        call    eesum
        neg     bx
        mov     [W.id+126], bx
        mov     [W.sum], bx
        mov     ax, 2200h
        mov     cl, 0
        call    vsend
        jc      .r
        mov     ax, 18*2
        call    tset
        mov     dx, [W.base]
        add     dx, 7
.w:     in      al, dx
        and     al, 88h
        cmp     al, 8
        je      .go
        call    tcheck
        jnc     .w
.r:     ret
.go:    mov     dx, [W.base]
        mov     si, W.id
        mov     cx, 256
        rep     outsw
        call    vans
        jc      .r
        mov     dx, [W.base]
        add     dx, 4
        in      al, dx
        mov     ah, al
        inc     dx
        in      al, dx
        xchg    al, ah
        cmp     ax, [W.sum]
        je      .ok
        stc
        ret
.ok:    mov     si, W.id                ; what the card holds now
        mov     di, W.cfg+14
        mov     cx, 64
        rep     movsw
        mov     byte [W.eeok], 1
        clc
        ret

;------------------------------------------------------------------------------
; 32-bit transfers: read the settings block that way and compare. Not on ISA.
; Both reads here, one after the other: the copy in W.cfg is older, and "settings" changes it.
width:  cmp     byte [W.type], 20h
        je      .r
        mov     di, W.id
        mov     cl, 1
        mov     ax, 1000h
        call    vread                   ; 16-bit
        jc      .r
        mov     cl, 1
        mov     ax, 1000h
        call    vendor
        jc      .r
        mov     ax, 2
        call    tset
.w:     call    tcheck
        jnc     .w
        mov     dx, [W.base]
        add     dx, 7
        in      al, dx
        and     al, 88h
        cmp     al, 8
        jne     .r
        sub     dx, 5
        cli
        in      al, dx
        in      al, dx
        in      al, dx
        sti
        sub     dx, 2
        mov     di, 8000h               ; (free in the work area)
        mov     cx, 128
        rep     insd
        mov     si, W.id
        mov     di, 8000h
        mov     cx, 128
        repe    cmpsd
        sete    [W.w32]
        mov     cx, 256                 ; a 16-bit path left half of it
.d:     mov     dx, [W.base]
        add     dx, 7
        in      al, dx
        test    al, 8
        jz      .r
        sub     dx, 7
        in      ax, dx
        loop    .d
.r:     cmp     byte [W.w32], 0
        je      .x
        call    bus16
        jnc     .x
        mov     byte [W.w32], 2         ; works, but the PC's memory bus is 16-bit
.x:     ret

; Is the PC's memory bus 16-bit (386SX, 486SLC)? Times 4096 word writes against 4096 dword writes,
; as Promise's BIOS V2.2 does: on a 32-bit bus they take about as long, on a 16-bit one the dwords
; take twice as long. CF = 16-bit. Uses 8000h-BFFFh of the work area. PIT channel 2 counts.
bus16:  pushad
        in      al, 61h
        mov     bl, al                  ; port 61h as it was
        mov     dl, 0
        call    .time
        mov     si, ax                  ; 16-bit writes
        mov     dl, 1
        call    .time                   ; 32-bit writes
        mov     al, bl
        out     61h, al
        cmp     ax, 40                  ; too fast to tell: not a 386SX
        jb      .wide
        mov     dx, si
        shr     dx, 1
        add     dx, si
        jc      .wide
        cmp     dx, ax                  ; CF: dwords took more than 1.5 times as long
        popad
        ret
.wide:  clc
        popad
        ret
.time:  mov     al, bl
        and     al, 0FCh                ; gate off, speaker off
        out     61h, al
        mov     al, 0B4h                ; channel 2, mode 2, both bytes
        out     43h, al
        mov     al, 0
        out     42h, al                 ; from 65536
        out     42h, al
        mov     al, bl
        and     al, 0FCh
        or      al, 1
        mov     di, 8000h
        mov     cx, 1000h
        cli
        out     61h, al                 ; gate on: it counts
        xor     eax, eax
        or      dl, dl
        jnz     .d
        rep     stosw
        jmp     .e
.d:     rep     stosd
.e:     mov     al, bl
        and     al, 0FCh
        out     61h, al                 ; gate off: it stops
        sti
        mov     al, 80h                 ; latch channel 2
        out     43h, al
        in      al, 42h
        mov     ah, al
        in      al, 42h
        xchg    al, ah
        neg     ax
        ret

; The POST line: what the data transfers will be
say_w32:
        mov     si, m_d16s
        cmp     byte [W.set+S_W32], 0
        jne     .p
        mov     si, m_d32
        cmp     byte [W.w32], 1
        je      .p
        mov     si, m_d16b
        cmp     byte [W.w32], 2
        je      .p
        mov     si, m_d16
.p:     jmp     print

;------------------------------------------------------------------------------
; Find and identify up to 4 drives. If none answers they may still be starting up.
drives: mov     byte [W.cur], 0         ; tries
.again: mov     byte [W.n], 0
        mov     si, W.i
        xor     bx, bx
.n:     push    bx
        push    si
        call    one
        pop     si
        pop     bx
        add     si, I_size
        inc     bx
        cmp     bl, 4
        jb      .n
        cmp     byte [W.n], 0
        jne     .r
        cmp     byte [W.dos], 0
        jne     .r
        inc     byte [W.cur]
        cmp     byte [W.cur], 10
        ja      .r
        cmp     byte [W.cur], 1
        jne     .q
        mov     si, m_wait
        call    print
.q:     mov     ax, 18
        call    tset
.w:     call    tcheck
        jnc     .w
        call    key
        jz      .again
.r:     mov     byte [W.cur], 0
        ret

one:    mov     al, bl                  ; drive there?
        mov     ah, 2
        mov     cl, 1
        call    vendor
        jc      .r
        mov     al, bl
        mov     ah, 20h
        mov     cl, 0
        mov     di, W.id
        call    vread
        jc      .r
        mov     ax, [W.id+2]
        or      ax, ax
        jz      .r
        cmp     byte [W.id+6], 0
        je      .r
        cmp     byte [W.id+12], 0
        je      .r
        cmp     ax, 16383
        jbe     .c
        mov     ax, 16383
.c:     mov     [si+I.d+DR.pcyl], ax
        mov     al, [W.id+6]
        cmp     al, 16
        ja      .r
        shl     bl, 6
        or      al, bl
        mov     [si+I.d+DR.phead], al
        mov     al, [W.id+12]
        mov     [si+I.d+DR.pspt], al
        call    piomode
        mov     byte [si+I.there], 1
        inc     byte [W.n]
        movzx   eax, word [si+I.d+DR.pcyl]
        movzx   ecx, byte [W.id+6]
        mul     ecx
        mov     cl, [W.id+12]
        mul     ecx
        mov     [si+I.chs], eax
        mov     [si+I.d+DR.total], eax
        test    byte [W.id+99], 2
        jz      .txt
        mov     byte [si+I.lba], 1
        cmp     byte [W.lbafw], 0       ; Promise's firmware stops at 8 GB
        je      .txt
        mov     ecx, [W.id+120]
        cmp     ecx, eax
        jbe     .txt
        cmp     ecx, 0FFFFFFFh
        jbe     .t
        mov     ecx, 0FFFFFFFh
.t:     mov     [si+I.d+DR.total], ecx
.txt:   lea     di, [si+I.model]
        mov     bx, W.id+54
        mov     cx, 20
.m:     mov     ax, [bx]
        xchg    al, ah
        stosw
        add     bx, 2
        loop    .m
.r:     ret

; Fastest PIO mode in the IDENTIFY data: word 64 (modes 3 and 4) if word 53 says it's there, else
; word 51 (0-2; often just 0 in the oldest drives)
piomode:
        mov     al, [W.id+103]
        cmp     al, 2
        jbe     .a
        mov     al, 2
.a:     test    byte [W.id+106], 2
        jz      .r
        mov     ah, [W.id+128]
        test    ah, 1
        jz      .b
        mov     al, 3
.b:     test    ah, 2
        jz      .r
        mov     al, 4
.r:     inc     ax
        mov     [si+I.pio], al
        ret

; INT 13h geometry for each drive: its own up to 1024 cylinders, else 63 sectors and
; 16-255 heads from the CHS size, as XTIDE Universal BIOS and V4.44 do
geometry:
        mov     si, W.i
        mov     bx, W.set+S_LBA
        mov     cx, 4
.n:     push    cx
        cmp     byte [si+I.there], 0
        je      .next
        mov     byte [si+I.trans], 0
        mov     al, [si+I.d+DR.phead]
        and     al, 1Fh
        mov     ah, [si+I.d+DR.pspt]
        mov     [si+I.d+DR.lhead], ax
        mov     ax, [si+I.d+DR.pcyl]
        cmp     ax, 1024
        jbe     .set
        mov     ax, 1024
        cmp     byte [bx], 0
        jne     .set                    ; LBA mode off: the first 504 MB
        mov     byte [si+I.trans], 1
        mov     eax, [si+I.chs]
        mov     dl, 16
        mov     ecx, 1024*16*63
.h:     cmp     eax, ecx
        jbe     .hh
        shl     ecx, 1
        shl     dl, 1
        jnz     .h
.hh:    or      dl, dl
        jnz     .h2
        mov     dl, 255
.h2:    mov     [si+I.d+DR.lhead], dl
        mov     byte [si+I.d+DR.lspt], 63
        movzx   ecx, dl
        imul    ecx, ecx, 63
        mov     eax, [si+I.d+DR.total]
        xor     edx, edx
        div     ecx
        cmp     eax, 1024
        jbe     .set
        mov     ax, 1024
.set:   mov     [si+I.d+DR.lcyl], ax
.next:  pop     cx
        inc     bx
        add     si, I_size
        loop    .n
        ret

; EAX = the capacity INT 13h gives, in MB (10^6); BX = drive, SI = its struc I
megabytes:
        push    ecx
        push    edx
        mov     eax, [si+I.d+DR.total]
        cmp     byte [bx+W.set+S_LBA], 0
        je      .a
        movzx   eax, word [si+I.d+DR.lcyl]
        movzx   ecx, byte [si+I.d+DR.lhead]
        mul     ecx
        mov     cl, [si+I.d+DR.lspt]
        mul     ecx
.a:     xor     edx, edx
        mov     ecx, 15625              ; * 512 / 10^6 = * 8 / 15625
        shl     eax, 3                  ; at most 2^31
        div     ecx
        pop     edx
        pop     ecx
        ret

show_drives:
        mov     si, W.i
        xor     bx, bx
.n:     cmp     byte [si+I.there], 0
        je      .next
        push    si
        mov     si, m_drv
        call    print
        pop     si
        mov     al, bl
        call    dig
        mov     al, ':'
        call    putc
        mov     al, ' '
        call    putc
        mov     cx, 40
        lea     di, [si+I.model]
.m:     mov     al, [di]
        cmp     al, ' '
        jae     .mc
        mov     al, ' '
.mc:    call    putc
        inc     di
        loop    .m
        call    megabytes
        push    si
        mov     cl, 7
        call    pnum
        mov     si, m_mb
        call    print
        pop     si
        push    si
        cmp     byte [bx+W.set+S_LBA], 0
        mov     di, m_chs
        jne     .t
        cmp     byte [si+I.lba], 0
        je      .t
        mov     di, m_islba
.t:     mov     si, di
        call    print
        pop     si
.next:  add     si, I_size
        inc     bx
        cmp     bl, 4
        jb      .n
        cmp     byte [W.n], 0
        jne     .r
        mov     si, m_nodrv
        jmp     print
.r:     ret

ask_f2: cmp     byte [W.f2], 0
        jne     .r
        mov     si, m_f2
        call    print
        mov     ax, 60
        call    tset
.l:     call    key
        jnz     .k
        call    tcheck
        jnc     .l
.k:     mov     si, m_clr
        call    print
.r:     ret

;------------------------------------------------------------------------------
; Give the card its settings
apply:  cmp     byte [W.set+S_HAND], 0
        je      .mode                   ; the PC BIOS sets the geometry it uses
        call    build
        mov     cl, [W.tb+TB.n]
        mov     di, W.tb+TB.drv
.g:     or      cl, cl
        jz      .mode
        push    cx
        call    geom
        pop     cx
        jnc     .ok
        mov     si, m_geo
        call    print
.ok:    add     di, DR_size
        dec     cl
        jmp     .g
.mode:  mov     cl, [W.set+S_MODE]
        inc     cx
        call    set_mode
        jnc     .sp
        mov     si, m_mode
        call    print
.sp:    cmp     byte [W.type], 43h
        jne     .r
; The PDC20230C's speed register, exactly as V4.44 sets it (DC4030VL-2 and EIDE4030Plus)
        mov     dx, [W.base]
        add     dx, 2
        in      al, dx
        or      al, 80h
        out     dx, al
        add     dx, 3
        in      al, dx
        cli
        sub     dx, 3
        in      al, dx
        add     dx, 204h
        in      al, dx
        in      al, dx
        sub     dx, 204h
        in      al, dx
        in      al, dx
        sti
        test    al, 80h
        jnz     .r                      ; it didn't open
        in      al, dx
        and     al, 0CFh
        mov     ah, 61h
        cmp     byte [W.set+S_SPEED], 0
        je      .v
        test    byte [W.cfg+11], 2
        jnz     .v
        mov     ah, 71h
.v:     or      al, ah
        out     dx, al
        mov     cx, 100
.d:     loop    .d
        add     dx, 3
        in      al, dx
.r:     ret

; Vendor command F9h for the drive at DI. CF = refused
geom:   mov     ax, 18*40
        call    busy
        jc      .r
        sub     dx, 6
        mov     al, [di+DR.phead]
        shr     al, 6
        out     dx, al
        inc     dx
        mov     al, [di+DR.pspt]
        out     dx, al
        inc     dx
        mov     al, 0
        out     dx, al
        inc     dx
        mov     al, [di+DR.pcyl]
        out     dx, al
        inc     dx
        mov     al, [di+DR.pcyl+1]
        out     dx, al
        inc     dx
        mov     al, [di+DR.phead]
        and     al, 1Fh
        dec     al
        out     dx, al
        inc     dx
        mov     al, 0F9h
        out     dx, al
        mov     ax, 18*10
        call    busy
        jc      .r
        test    al, 1
        jz      .r
        stc
.r:     ret

; The run-time table, in W.tb
build:  pushad
        mov     di, W.tb
        mov     cx, 64
        xor     ax, ax
        rep     stosw
        mov     byte [W.tb+TB.call], 9Ah
        mov     word [W.tb+TB.call+1], i13_entry
        mov     [W.tb+TB.call+3], cs
        mov     al, [W.w32]
        and     al, DF_32               ; (2: 16-bit memory bus)
        cmp     byte [W.set+S_W32], 0   ; "16-bit Only"
        je      .w
        mov     al, 0
.w:     mov     [W.tb+TB.flags], al
        mov     ax, [W.base]
        mov     [W.tb+TB.base], ax
        mov     si, W.i
        mov     di, W.tb+TB.drv
        xor     bx, bx
        mov     dl, 10h
.n:     cmp     byte [si+I.there], 0
        je      .next
        inc     byte [W.tb+TB.n]
        cmp     byte [bx+W.set+S_LBA], 0
        je      .copy
        or      [W.tb+TB.flags], dl
.copy:  push    si
        add     si, I.d
        mov     cx, DR_size
        rep     movsb
        pop     si
        push    di
        push    bx
        mov     bl, [W.tb+TB.n]
        cmp     bl, 2
        ja      .f
        mov     bh, 0
        dec     bx
        shl     bx, 4
        add     bx, W.tb+TB.fd0
        call    fdpt
.f:     pop     bx
        pop     di
        shl     dl, 1
.next:  add     si, I_size
        inc     bx
        cmp     bl, 4
        jb      .n
        ; the PC BIOS's own drives, from CMOS: they are ours too
        mov     al, 92h
        out     70h, al
        out     0EBh, al
        in      al, 71h
        mov     ah, 0
        test    al, 0F0h
        jz      .a
        inc     ah
.a:     test    al, 0Fh
        jz      .b
        inc     ah
.b:     mov     al, 0Fh
        out     70h, al                 ; NMI on again
        out     0EBh, al
        in      al, 71h
        mov     al, [fs:75h]
        cmp     ah, al
        jbe     .c
        mov     ah, al
.c:     mov     cl, [W.tb+TB.n]
        sub     cl, ah
        mov     [W.tb+TB.delta], cl
        add     al, cl
        mov     [W.tb+TB.total], al
        popad
        ret

; INT 41h/46h table at BX for the drive at SI
fdpt:   mov     ax, [si+I.d+DR.lcyl]
        mov     [bx], ax
        mov     al, [si+I.d+DR.lhead]
        mov     [bx+2], al
        mov     al, [si+I.d+DR.lspt]
        mov     [bx+14], al
        mov     ax, [si+I.d+DR.pcyl]
        mov     [bx+12], ax             ; landing zone
        cmp     byte [si+I.trans], 0
        je      .plain
        mov     byte [bx+3], 0A0h       ; translated: the drive's own geometry follows
        mov     [bx+9], ax
        mov     al, [si+I.d+DR.pspt]
        mov     [bx+4], al
        mov     al, [si+I.d+DR.phead]
        and     al, 1Fh
        mov     [bx+11], al
.plain: mov     al, [si+I.d+DR.phead]
        and     al, 1Fh
        cmp     al, 8
        jbe     .s
        mov     byte [bx+8], 8
.s:     cmp     byte [bx+3], 0A0h
        jne     .r
        mov     di, bx
        mov     cx, 15
        mov     al, 0
.a:     add     al, [di]
        inc     di
        loop    .a
        neg     al
        mov     [di], al
.r:     ret

;------------------------------------------------------------------------------
; Hook INT 13h. Not for a card at 170h: V4.44 leaves that one to the operating system too.
install:
        cmp     byte [W.set+S_HAND], 0
        je      .r
        cmp     byte [W.sec], 0
        jne     .r
        cmp     byte [W.tb+TB.n], 0
        jne     .go
.r:     ret
.go:    cmp     byte [W.set+S_HAND], 2
        je      .turbo
        mov     ax, cs                  ; the RAM at the end of the card's ROM window
        add     ax, WIN/16
        mov     es, ax
        call    .ram
        je      .place
        mov     bx, 1                   ; none, or shadowed: 1 KB of base memory
        call    .steal
        jmp     .place
.turbo: mov     bx, (RES_SIZE+TB_size+1023)/1024
        call    .steal
        xor     di, di
        xor     si, si
        mov     cx, RES_SIZE/2
        cs rep  movsw
        mov     ax, es
        mov     [W.tb+TB.call+3], ax
        add     ax, RES_SIZE/16
        mov     es, ax
.place: push    fs
        push    0
        pop     fs
        mov     eax, [fs:13h*4]
        mov     [W.tb+TB.old], eax
        mov     si, W.tb
        xor     di, di
        mov     cx, TB_size/2
        rep     movsw
        cli
        mov     word [fs:13h*4], 0
        mov     [fs:13h*4+2], es
        mov     word [fs:41h*4], TB.fd0
        mov     [fs:41h*4+2], es
        cmp     byte [W.tb+TB.n], 2
        jb      .one
        mov     word [fs:46h*4], TB.fd1
        mov     [fs:46h*4+2], es
.one:   sti
        pop     fs
        mov     al, [W.tb+TB.total]
        mov     [fs:75h], al
        mov     byte [fs:74h], 0
        push    ds
        pop     es
        ret
; ZF: 128 bytes of RAM at ES:0
.ram:   mov     eax, 0A55A3CC3h
        call    .rt
        jne     .rr
        not     eax
.rt:    xor     di, di
        mov     cx, 32
.w:     stosd
        rol     eax, 1
        loop    .w
        mov     cx, 32
.c:     sub     di, 4
        ror     eax, 1
        cmp     [es:di], eax
        jne     .rr
        loop    .c
        cmp     eax, eax
.rr:    ret
; BX KB off the top of base memory -> ES
.steal: mov     ax, [fs:13h]
        sub     ax, bx
        mov     [fs:13h], ax
        shl     ax, 6
        mov     es, ax
        ret

;==============================================================================
; Setup. Same layout and keys as V4.44.
A_TEXT  equ     17h
A_HI    equ     1Fh
A_BAR   equ     70h
A_TITLE equ     7Fh

setup:  mov     ax, [fs:49h]
        mov     word [W.vid], 0B800h
        cmp     al, 7
        jne     .col
        mov     word [W.vid], 0B000h
.col:   mov     si, W.set
        mov     di, W.old
        mov     cx, 10
        rep     movsb
        mov     ah, 1                   ; no cursor
        mov     cx, 2000h
        int     10h
.main:  call    clear
        mov     dx, 060Dh
        mov     cx, 0D35h
        mov     si, box1
        call    box
        mov     di, l_main
        call    labels
.k:     call    getkey
        cmp     ah, 3Bh
        jne     .k2
        call    config
        jmp     .main
.k2:    cmp     ah, 3Ch
        jne     .kr
        call    check
        jmp     .main
.kr:    cmp     ah, 3Dh
        jne     .k3
        call    rates
        jmp     .main
.k3:    cmp     ah, 43h
        je      .exit
        cmp     ah, 1
        jne     .k
.exit:  mov     ah, 0                   ; clear, with the cursor back
        mov     al, [fs:49h]
        int     10h
        ret

getkey: mov     ah, 0
        int     16h
        ret

clear:  push    es
        mov     es, [W.vid]
        xor     di, di
        mov     ax, A_TITLE*256+' '
        mov     cx, 80
        rep     stosw
        mov     ah, A_TEXT
        mov     cx, 80*24
        rep     stosw
        pop     es
        mov     si, t_title
        mov     dx, 000Bh
        mov     ah, A_TITLE
; CS:SI at row DH, column DL, attribute AH
puts:   push    es
        push    di
        push    ax
        call    where
        pop     ax
.l:     cs lodsb
        or      al, al
        jz      .r
        stosw
        jmp     .l
.r:     pop     di
        pop     es
        ret
where:  mov     es, [W.vid]
        mov     al, 80
        mul     dh
        mov     di, ax
        movzx   ax, dl
        add     di, ax
        add     di, di
        ret
; DS:SI, CX characters
putd:   push    es
        push    di
        push    ax
        call    where
        pop     ax
.l:     lodsb
        cmp     al, ' '
        jae     .c
        mov     al, ' '
.c:     stosw
        loop    .l
        pop     di
        pop     es
        ret
; EAX in CL places at DH/DL, attribute CH
putn:   push    si
        push    di
        push    cx
        mov     di, W.id+500
        call    num
        mov     si, di
        mov     ah, ch
        mov     ch, 0
        call    putd
        pop     cx
        pop     di
        pop     si
        ret
; Box at DH/DL, CH rows, CL columns (both without the frame), characters at CS:SI
box:    push    es
        push    dx
        call    where
        mov     bx, cx
        mov     ah, A_TEXT
        call    .line
        add     si, 3
.v:     inc     dh
        push    ax
        call    where
        pop     ax
        push    si
        call    .line
        pop     si
        dec     bh
        jnz     .v
        add     si, 3
        inc     dh
        push    ax
        call    where
        pop     ax
        call    .line
        pop     dx
        pop     es
        ret
.line:  mov     al, [cs:si]
        stosw
        mov     al, [cs:si+1]
        movzx   cx, bl
        rep     stosw
        mov     al, [cs:si+2]
        stosw
        ret
box1    db      0DAh, 0C4h, 0BFh, 0B3h, ' ', 0B3h, 0C0h, 0C4h, 0D9h
box2    db      0C9h, 0CDh, 0BBh, 0BAh, ' ', 0BAh, 0C8h, 0CDh, 0BCh

; List at CS:DI: row, column, attribute, text, 0; ends with FFh
labels: mov     dh, [cs:di]
        cmp     dh, 0FFh
        je      .r
        mov     dl, [cs:di+1]
        mov     ah, [cs:di+2]
        lea     si, [di+3]
        call    puts
        mov     di, si
        jmp     labels
.r:     ret

;--------------------------------------------------------------- [F1] Set-up
config: call    clear
        mov     dx, 0100h
        mov     cx, 144Eh
        mov     si, box2
        call    box
        mov     di, l_conf
        call    labels
        mov     si, [W.name]
        mov     dx, 0105h
        mov     ah, A_HI
        call    puts
        mov     ax, si                  ; close the bracket behind the name
        sub     ax, [W.name]
        mov     dx, 0104h
        add     dl, al
        mov     si, t_brk
        mov     ah, A_TEXT
        call    puts
        mov     dx, 163Eh
        movzx   eax, word [W.kb]
        mov     cx, A_HI*256+5
        call    putn
        test    byte [W.items], 10h
        mov     di, l_save
        jnz     .kl
        mov     di, l_use
.kl:    call    labels
        mov     byte [W.cur], 0
.draw:  call    draw
.k:     call    getkey
        cmp     ah, 1
        je      .esc
        cmp     ah, 44h
        je      .f10
        cmp     ah, 48h
        je      .up
        cmp     ah, 50h
        je      .down
        cmp     ah, 4Bh
        je      .prev
        cmp     ah, 4Dh
        je      .next
        cmp     al, ' '
        je      .next
        jmp     .k
.up:    call    .step
        db      -1
.down:  call    .step
        db      1
.step:  pop     bx
        mov     al, [cs:bx]
        mov     cx, 10
.s:     add     [W.cur], al
        cmp     byte [W.cur], 0FFh
        jne     .s1
        mov     byte [W.cur], 9
.s1:    cmp     byte [W.cur], 10
        jne     .s2
        mov     byte [W.cur], 0
.s2:    push    ax
        mov     bl, [W.cur]
        cmp     bl, S_LBA
        jb      .s3
        cmp     byte [W.dos], 0         ; from DOS, a drive's LBA mode only matters if it
        je      .s3                     ; can be saved
        test    byte [W.items], 10h
        jnz     .s3
        pop     ax
        jmp     .s4
.s3:    call    has
        pop     ax
        jnz     .draw
.s4:    loop    .s
        jmp     .draw
.prev:  mov     al, -1
        jmp     .chg
.next:  mov     al, 1
.chg:   movzx   bx, byte [W.cur]
        mov     cl, [cs:bx+i_count]
        add     al, [bx+W.set]
        jns     .c1
        mov     al, cl
        dec     al
.c1:    cmp     al, cl
        jb      .c2
        mov     al, 0
.c2:    mov     [bx+W.set], al
        call    geometry
        jmp     .draw
.esc:   mov     si, W.set               ; changed?
        mov     di, W.old
        mov     cx, 10
        repe    cmpsb
        je      .r
        mov     si, t_quit
        call    bar
.q:     call    getkey
        or      al, 20h
        cmp     al, 'n'
        jne     .q1
        test    byte [W.items], 10h
        mov     di, l_save
        jnz     .ql
        mov     di, l_use
.ql:    call    labels
        jmp     .draw
.q1:    cmp     al, 'y'
        jne     .q
        mov     si, W.old
        mov     di, W.set
        mov     cx, 10
        rep     movsb
        call    geometry
.r:     ret
.f10:   test    byte [W.items], 10h
        jz      .use
        mov     si, t_saving
        call    bar
        call    save
        jc      .fail
        cmp     byte [W.dos], 0
        jne     .doss
        mov     si, t_boot
        call    bar
        mov     al, [W.set+S_ADDR]      ; the card takes these over at a hardware reset only
        mov     ah, [W.set+S_IRQ]
        cmp     al, [W.old+S_ADDR]
        jne     .hard
        cmp     ah, [W.old+S_IRQ]
        je      .soft
.hard:  mov     si, t_hard
        call    bar
        call    getkey
.soft:  mov     si, restart             ; the ROM may move to its new address now, so
        mov     di, W.id                ; this has to run in RAM
        mov     cx, RESTART_SIZE
        push    di
.cp:    cs lodsb
        mov     [di], al
        inc     di
        loop    .cp
        pop     di
        push    ds
        push    di
        retf
.doss:  mov     si, t_later
        jmp     .msg
.fail:  mov     si, t_fail
.msg:   call    bar
        call    getkey
        jmp     .keep
.use:   mov     cl, [W.set+S_MODE]      ; no EEPROM: just use them
        inc     cx
        call    set_mode
.keep:  mov     si, W.set
        mov     di, W.old
        mov     cx, 10
        rep     movsb
        ret

; Reset the card, so that it reads its EEPROM again, then the PC. DS = work area. Runs in RAM.
restart:
        sti
        mov     dx, [W.base]
        add     dx, 206h
        mov     al, 0Eh
        out     dx, al
        mov     bx, [fs:6Ch]
.a:     mov     ax, [fs:6Ch]
        sub     ax, bx
        cmp     ax, 2
        jb      .a
        mov     al, 0Ah
        out     dx, al
.b:     mov     ax, [fs:6Ch]
        sub     ax, bx
        cmp     ax, 18                  ; it takes a moment to get busy, and 3 s or so in all
        jb      .b
        cmp     ax, 18*15
        ja      .c
        mov     dx, [W.base]
        add     dx, 7
        in      al, dx
        test    al, 80h
        jnz     .b
.c:     mov     al, 0FEh
        out     64h, al
        jmp     .c
RESTART_SIZE equ $-restart

; CS:SI in the bottom line
bar:    push    si
        mov     si, t_bar
        mov     dx, 1701h
        mov     ah, A_BAR
        call    puts
        pop     si
        mov     dx, 1704h
        mov     ah, A_BAR
        jmp     puts

; NZ: the card has setting BL (and the drive is there)
has:    push    si
        movzx   bx, bl
        bt      [W.items], bx
        setc    al
        cmp     bl, S_LBA
        jb      .r
        imul    si, bx, I_size
        and     al, [si+W.i-S_LBA*I_size+I.there]
.r:     pop     si
        or      al, al
        ret

draw:   xor     bx, bx
.n:     push    bx
        call    has
        jz      .skip
        cmp     bl, S_LBA
        jae     .drv
        mov     dh, [cs:bx+i_row]
        mov     dl, 4
        mov     di, bx
        add     di, di
        mov     si, [cs:di+i_label]
        mov     ah, A_TEXT
        call    puts
        mov     al, [bx+W.set]
        mov     ah, 0
        add     ax, ax
        mov     si, [cs:di+i_text]
        add     si, ax
        mov     si, [cs:si]
        push    si
        mov     si, t_blank
        mov     dl, 34
        mov     ah, A_TEXT
        call    puts
        pop     si
        mov     ah, A_TEXT
        cmp     bl, [W.cur]
        jne     .a
        mov     ah, A_BAR
.a:     mov     dl, 34
        call    puts
.skip:  pop     bx
        inc     bx
        cmp     bl, 10
        jb      .n
        ret
.drv:   sub     bl, S_LBA
        imul    si, bx, I_size
        add     si, W.i
        mov     dh, bl
        add     dh, dh
        add     dh, 15
        push    bx
        mov     dl, 23                  ; geometry
        movzx   eax, word [si+I.d+DR.lcyl]
        mov     cx, A_HI*256+7
        call    putn
        mov     dl, 35
        movzx   eax, byte [si+I.d+DR.lhead]
        mov     cl, 5
        call    putn
        mov     dl, 46
        movzx   eax, byte [si+I.d+DR.lspt]
        mov     cl, 5
        call    putn
        pop     bx
        push    bx
        call    megabytes
        mov     dl, 67
        mov     cx, A_HI*256+7
        call    putn
        pop     bx
        cmp     byte [bx+W.set+S_LBA], 0
        jne     .off
        mov     di, t_auto
        cmp     byte [si+I.lba], 0
        jne     .put
        mov     di, t_echs
        jmp     .put
.off:   mov     di, t_off
.put:   mov     si, di
        add     bl, S_LBA
        mov     ah, A_TEXT
        cmp     bl, [W.cur]
        jne     .b
        mov     ah, A_BAR
.b:     mov     dl, 57
        call    puts
        jmp     .skip

i_row   db      2, 4, 6, 8, 10, 12
i_count db      3, 3, 4, 2, 6, 2, 2, 2, 2, 2
i_label dw      t_i0, t_i1, t_i2, t_i3, t_i4, t_i5
i_text  dw      v_mode, v_hand, v_irq, v_speed, v_addr, v_w32
v_mode  dw      t_m0, t_m1, t_m2
v_hand  dw      t_h0, t_h1, t_h2
v_irq   dw      t_q0, t_q1, t_q2, t_q3
v_speed dw      t_s0, t_s1
v_addr  dw      t_a0, t_a1, t_a2, t_a3, t_a4, t_a5
v_w32   dw      t_w0, t_w1

;--------------------------------------------------------------- [F2] Drives
check:  xor     bx, bx
.show:  push    bx
        call    clear
        mov     dx, 0100h
        mov     cx, 144Eh
        mov     si, box2
        call    box
        mov     di, l_check
        call    labels
        pop     bx
        push    bx
        movzx   eax, bl
        mov     cx, A_HI*256+1
        mov     dx, 0426h
        call    putn
        imul    si, bx, I_size
        add     si, W.i
        mov     di, l_nodrv
        cmp     byte [si+I.there], 0
        je      .none
        push    si
        mov     di, l_info
        call    labels
        pop     si
        push    si
        add     si, I.model
        mov     cx, 40
        mov     dx, 0726h
        mov     ah, A_HI
        call    putd
        pop     si
        mov     dx, 0A26h
        movzx   eax, word [si+I.d+DR.pcyl]
        mov     cx, A_HI*256+9
        call    putn
        inc     dh
        movzx   eax, byte [si+I.d+DR.phead]
        and     al, 1Fh
        call    putn
        inc     dh
        movzx   eax, byte [si+I.d+DR.pspt]
        call    putn
        mov     dh, 0Fh
        movzx   eax, word [si+I.d+DR.lcyl]
        call    putn
        inc     dh
        movzx   eax, byte [si+I.d+DR.lhead]
        call    putn
        inc     dh
        movzx   eax, byte [si+I.d+DR.lspt]
        call    putn
        mov     dh, 13h
        mov     eax, [si+I.d+DR.total]
        call    putn
        inc     dh
        pop     bx
        push    bx
        call    megabytes
        mov     cx, A_HI*256+9
        call    putn
        jmp     .key
.none:  call    labels
.key:   pop     bx
.k:     call    getkey
        cmp     ah, 1
        je      .r
        cmp     ah, 3Bh
        jne     .k
        inc     bx
        and     bx, 3
        jmp     .show
.r:     ret

;--------------------------------------------------------------- [F3] Transfer rates
; Three figures, two seconds each, reads only, through our own INT 13h code:
;  1. the same sectors, cache on: they come from the card's memory, so this is card to PC
;  2. the same sectors, cache off: most drives give them from their own buffer, so this has the
;     cable's speed in it
;  3. in order from the start of the disk, cache off
R_TICKS equ     36
R_BUF   equ     4000h                   ; 32 KB in the work area
R_ROW   equ     0Ah

rates:  xor     bx, bx
.show:  push    bx
        call    clear
        mov     dx, 0100h
        mov     cx, 144Eh
        mov     si, box2
        call    box
        mov     di, l_rate
        call    labels
        pop     bx
        push    bx
        movzx   eax, bl
        mov     cx, A_HI*256+1
        mov     dx, 0426h
        call    putn
        imul    si, bx, I_size
        add     si, W.i
        mov     di, l_nodrv
        cmp     byte [si+I.there], 0
        je      .none
        push    si
        mov     di, l_rinfo
        call    labels
        pop     si
        push    si
        add     si, I.model
        mov     cx, 40
        mov     dx, 0726h
        mov     ah, A_HI
        call    putd
        pop     si
        movzx   eax, byte [si+I.pio]
        dec     ax
        js      .nopio
        mov     cx, A_HI*256+5
        mov     dx, 1130h
        call    putn
.nopio: call    measure
        mov     di, l_rbar
        jnc     .lab
        mov     di, l_rfail
.lab:   call    labels
        jmp     .key
.none:  call    labels
.key:   pop     bx
.k:     call    getkey
        cmp     ah, 1
        je      .r
        cmp     al, ' '
        je      .show
        cmp     ah, 3Bh
        jne     .k
        inc     bx
        and     bx, 3
        jmp     .show
.r:     ret

; SI = the drive's struc I. CF = failed. The cache mode is put back in any case.
measure:
        call    build                   ; the table INT 13h uses, with just this drive in it
        push    si
        add     si, I.d
        mov     di, W.tb+TB.drv
        mov     cx, DR_size
        rep     movsb
        pop     si
        cmp     byte [W.dos], 0         ; at start-up the card may not know the drive's geometry
        jne     .mode                   ; yet. From DOS leave it alone: the disk is in use
        cmp     byte [W.set+S_HAND], 0
        je      .mode                   ; and the PC BIOS sets its own
        mov     di, W.tb+TB.drv
        call    geom
        jc      .r
.mode:  mov     cl, 0
        call    set_mode
        jc      .r
        mov     dx, [W.base]
        add     dx, 2
        in      al, dx
        mov     ah, al
        dec     ah
        cmp     ah, 2
        ja      .bad
        mov     [W.rmode], al
        mov     cl, 2                   ; cache on
        call    set_mode
        jc      .back
        mov     dh, R_ROW
        mov     cl, 32
        xor     eax, eax
        call    rate
        jc      .back
        mov     cl, 3                   ; cache off
        call    set_mode
        jc      .back
        mov     dh, R_ROW+2
        mov     cl, 32
        xor     eax, eax
        call    rate
        jc      .back
        mov     dh, R_ROW+4
        mov     cl, 64
        mov     eax, 64
        call    rate
.back:  pushf
        mov     cl, [W.rmode]
        call    set_mode
        jc      .lost
        popf
.r:     ret
.lost:  popf
.bad:   stc
        ret

; CL sectors a read, EAX = how far to move on after each, DH = the row for the answer. CF = failed
rate:   push    dx
        mov     [W.rcnt], cl
        mov     [W.rstep], eax
        xor     eax, eax
        mov     [W.rlba], eax
        mov     [W.rdone], eax
        call    .read                   ; the first one isn't timed
        jc      .out
        mov     ax, [fs:6Ch]
.edge:  cmp     ax, [fs:6Ch]
        je      .edge
        mov     ax, [fs:6Ch]
        mov     [W.rt], ax
.l:     call    .read
        jc      .out
        movzx   eax, byte [W.rcnt]
        add     [W.rdone], eax
        mov     cx, [fs:6Ch]
        sub     cx, [W.rt]
        cmp     cx, R_TICKS
        jb      .l
; hundredths of a MB (10^6) a second = sectors * 512 * 18.2065 / 10^4 / ticks
        mov     eax, [W.rdone]
        mov     edx, 61091              ; 0.93218 * 65536
        mul     edx
        shrd    eax, edx, 16
        xor     edx, edx
        movzx   ecx, cx
        div     ecx
        pop     dx
        mov     dl, 33h
        call    putr
        clc
        ret
.out:   pop     dx
        ret

.read:  pushad
        push    ds
        push    es
        mov     eax, [W.rlba]
        movzx   ecx, byte [W.rcnt]
        mov     edx, [W.rstep]
        add     edx, eax
        mov     [W.rlba], edx
        add     edx, ecx                ; the end of the drive: start again
        cmp     edx, [W.tb+TB.drv+DR.total]
        jbe     .in
        mov     dword [W.rlba], 0
.in:    mov     bx, ds
        add     bx, W.tb/16
        mov     ds, bx                  ; DS:0 = the table
        mov     si, R_BUF
        mov     di, TB.drv
        sub     sp, 64                  ; a frame like the one INT 13h makes
        mov     bp, sp
        add     bp, L_SIZE
        mov     byte [bp+L_OP], 0
        call    xfer
        add     sp, 64
        cmp     ah, 1                   ; CF unless AH = 0
        cmc
        pop     es
        pop     ds
        popad
        ret

; EAX hundredths at DH/DL as "  0.00"
putr:   push    dx
        mov     di, W.id+490
        mov     cx, 6
        mov     ebx, 10
.l:     cmp     cl, 4
        jne     .d
        mov     byte [di], '.'
        jmp     .n
.d:     cmp     cl, 3
        jae     .dd
        or      eax, eax
        mov     dl, ' '
        jz      .p
.dd:    xor     edx, edx
        div     ebx
        add     dl, '0'
.p:     mov     [di], dl
.n:     dec     di
        loop    .l
        lea     si, [di+1]
        pop     dx
        mov     cx, 6
        mov     ah, A_HI
        jmp     putd

;==============================================================================
m_386   db      13, 10, 'The cache card BIOS needs a 386 or later.', 13, 10, 0
m_hello db      13, 10, 'Cache Card BIOS V0.5  Copyright (C) 2026 Douglar', 13, 10, 0
m_none  db      'No Promise cache card found.', 13, 10, 0
m_pri   db      'Primary Controller: ', 0
m_sec   db      'Secondary Controller: ', 0
m_fw    db      ', Firmware V', 0
m_lba   db      ' LBA, up to 128 GB', 13, 10, 0
m_nolba db      ' (original: 8 GB limit)', 13, 10, 0
m_mem   db      'Cache Memory Test (Hit A Key To Abort).  ', 0
m_k     db      'K', 13, 10, 0
m_memf  db      13, 10, 'Memory test failed !', 13, 10, 0
m_ee    db      'EEPROM Check Sum Error !! Use Default Settings.', 13, 10, 0
m_wait  db      'Waiting for the drives...', 13, 10, 0
m_drv   db      '  Drive ', 0
m_mb    db      ' MB  ', 0
m_chs   db      'CHS', 13, 10, 0
m_islba db      'LBA', 13, 10, 0
m_nodrv db      '  No drives found.', 13, 10, 0
m_d32   db      'Data Transfers: 32-bit', 13, 10, 0
m_d16   db      'Data Transfers: 16-bit', 13, 10, 0
m_d16b  db      'Data Transfers: 16-bit (16-bit memory bus)', 13, 10, 0
m_d16s  db      'Data Transfers: 16-bit (set in setup)', 13, 10, 0
m_f2    db      'Press F2 to Enter Cache Setup Utility ....', 0
m_clr   db      13, '                                          ', 13, 0
m_geo   db      'Drive initialization failed !!', 13, 10, 0
m_mode  db      'Set Cache Mode Failed !!', 13, 10, 0

t_title db      'Cache Setup Utility V0.5   Copyright (C) 2026 Douglar', 0
l_main  db      6, 33, A_TEXT, '[ Main Menu ]', 0
        db      9, 21, A_TEXT, 'Set-up Configuration.........[    ]', 0
        db      9, 52, A_HI, 'F1', 0
        db      12, 21, A_TEXT, 'Check Drive Parameters.......[    ]', 0
        db      12, 52, A_HI, 'F2', 0
        db      15, 21, A_TEXT, 'Measure Transfer Rates.......[    ]', 0
        db      15, 52, A_HI, 'F3', 0
        db      18, 21, A_TEXT, 'Exit.........................[    ]', 0
        db      18, 52, A_HI, 'F9', 0
        db      0FFh
l_conf  db      1, 32, A_TEXT, '[ Set-up Menu ]', 0
        db      1, 3, A_TEXT, '[ ', 0
        db      14, 4, A_TEXT, 'Drive Parameters:', 0
        db      14, 23, A_HI, 'Cylinder     Head      Sector    LBA Mode  Capacity(MB)', 0
        db      15, 13, A_TEXT, 'Drive 0:', 0
        db      17, 13, A_TEXT, 'Drive 1:', 0
        db      19, 13, A_TEXT, 'Drive 2:', 0
        db      21, 13, A_TEXT, 'Drive 3:', 0
        db      22, 53, A_TEXT, '[Cache : ', 0
        db      22, 67, A_TEXT, 'K]', 0
        db      0FFh
l_save  db      23, 1, A_BAR, '  [', 24, ' ', 25, ']..Move   [Space]..Option   [Esc]..Main Menu   [F10]..Save & Exit      ', 0
        db      0FFh
l_use   db      23, 1, A_BAR, '  [', 24, ' ', 25, ']..Move   [Space]..Option   [Esc]..Main Menu   [F10]..Use Until Reset  ', 0
        db      0FFh
t_brk   db      ' ]', 0
t_bar   times   78 db ' '
        db      0
t_quit  db      'Want to quit without saving (Y/N) ?', 0
t_saving db     'Saving...  Please wait.', 0
t_boot  db      'OK !!  System will reboot, please wait !!', 0
t_hard  db      'OK !!  Now press the PC', 39, 's reset button, or switch it off and on.', 0
t_later db      'OK !!  They work after a reset or power-off.  Hit a key.', 0
t_fail  db      'Failed !!  The card did not save the settings.  Hit a key.', 0
t_i0    db      'Cache Mode..................:', 0
t_i1    db      'Disk I/O Handler............:', 0
t_i2    db      'Interrupt Selection.........:', 0
t_i3    db      'Bus Speed...................:', 0
t_i4    db      'BIOS Address................:', 0
t_i5    db      'Data Transfers..............:', 0
t_blank times   42 db ' '
        db      0
t_m0    db      ' Turbo [Cache Enabled/Deferred Write] ', 0
t_m1    db      ' Fast [Cache Enabled/Write Through] ', 0
t_m2    db      ' Cache Disabled ', 0
t_h0    db      ' Normal [Main Board BIOS] ', 0
t_h1    db      ' Fast [Card BIOS] ', 0
t_h2    db      ' Turbo [Card BIOS in RAM, takes 2 KB] ', 0
t_q0    db      ' Dual-controller [Primary] ', 0
t_q1    db      ' Dual-controller [Secondary IRQ 12] ', 0
t_q2    db      ' Dual-controller [Secondary IRQ 15] ', 0
t_q3    db      ' Single-controller [Default] ', 0
t_s0    db      ' Less Than 50MHz ', 0
t_s1    db      ' 50MHz Or Faster ', 0
t_a0    db      ' C8000H ', 0
t_a1    db      ' CC000H ', 0
t_a2    db      ' D0000H ', 0
t_a3    db      ' D4000H ', 0
t_a4    db      ' D8000H ', 0
t_a5    db      ' DC000H ', 0
t_w0    db      ' Auto [32-bit If It Works] ', 0
t_w1    db      ' 16-bit Only ', 0
t_auto  db      ' Auto ', 0
t_echs  db      ' CHS  ', 0
t_off   db      ' Off  ', 0
l_check db      4, 32, A_TEXT, 'Drive   Information', 0
        db      23, 1, A_BAR, '  [F1]..Next Drive                                         [Esc]..Main Menu   ', 0
        db      0FFh
l_info  db      7, 25, A_TEXT, 'Drive Model:', 0
        db      9, 14, A_HI, 'Native Parameters', 0
        db      10, 17, A_TEXT, 'Number of Cylinders:', 0
        db      11, 21, A_TEXT, 'Number of Heads:', 0
        db      12, 19, A_TEXT, 'Sectors per Track:', 0
        db      14, 14, A_HI, 'Parameters used by INT 13h', 0
        db      15, 17, A_TEXT, 'Number of Cylinders:', 0
        db      16, 21, A_TEXT, 'Number of Heads:', 0
        db      17, 19, A_TEXT, 'Sectors per Track:', 0
        db      19, 23, A_TEXT, 'Total Sectors:', 0
        db      20, 24, A_TEXT, 'Capacity(MB):', 0
        db      0FFh
l_rate  db      4, 32, A_TEXT, 'Drive   Transfer Rates', 0
        db      23, 1, A_BAR, '  [F1]..Next Drive         [Space]..Measure Again            [Esc]..Main Menu  ', 0
        db      0FFh
l_rinfo db      7, 25, A_TEXT, 'Drive Model:', 0
        db      10, 14, A_TEXT, 'Card Cache to PC...................:         MB/s', 0
        db      12, 14, A_TEXT, 'Same Sectors, Cache Off............:         MB/s', 0
        db      14, 14, A_TEXT, 'Disk in Order, Cache Off...........:         MB/s', 0
        db      17, 14, A_TEXT, 'Fastest PIO Mode the Drive Lists:', 0
        db      20, 14, A_TEXT, 'Measuring, 6 seconds...  It only reads.', 0
        db      0FFh
l_rbar  db      20, 14, A_TEXT, 'Done.                                  ', 0
        db      0FFh
l_rfail db      20, 14, A_HI, 'Failed: the card or drive gave an error.', 0
        db      0FFh
l_nodrv db      9, 30, A_HI, 'Drive does not exist', 0
        db      0FFh

CODE_END:
        times   CODESIZE-($-$$) db 0FFh       ; an error here: the code is too long
