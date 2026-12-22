; LBA28 for the PC side of the Tekram / BusLogic 2.0x BIOS.
;
; Replaces the resident INT 13h and its installer (same place in the image) and
; adds the geometry hooks that POST and the setup utility share. The card's
; option ROM loads this image into RAM, so all of it may be written to.
; bios.pl supplies target.inc and patches the callers.
;
; New here: INT 13h reaches 128 GB per drive (AH=42h etc., 64-bit block numbers),
; drives over 4 GB get 255 heads and 63 sectors, and all transfers use the
; card's own C0h/C1h commands, which take a plain sector number on all 4 drives.

        cpu     286
        bits    16
%include "bios.inc"
        org     B_HDR                   ; a multiple of 16 on every card
%if B_HDR & 15
%error INT 13h data not on a paragraph
%endif

INST_AT equ     0C000h
LBAMIN  equ     7Eh                     ; 7E0000h sectors: more than 8192 x 16 x 63

; ==== Resident part: copied to the top of memory at the same offset =========
hdr:    db      30h                     ; 32h: this PC and card can do 32-bit I/O
        db      0                       ; (POST uses this byte: keep it here)
port:   dw      1F0h
first:  db      80h
count:  db      0
old13:  dd      0
romseg: dw      0
pic:    db      0
irqbit: db      40h
        align   2, db 0
; Per drive: BIOS cylinders, heads, sectors, total sectors, and what IDENTIFY says
; for cylinders, heads, sectors
D_CYL   equ     0
D_HEAD  equ     2
D_SPT   equ     3
D_TOT   equ     4
D_PCYL  equ     8
D_PHEAD equ     10
D_PSPT  equ     11
D_SIZE  equ     12
drives: times 4*D_SIZE db 0

; Stack frame: PUSHA under ES and DS
F_DI    equ     0
F_SI    equ     2
F_BX    equ     8
F_DX    equ     10
F_CX    equ     12
F_AX    equ     14
F_ES    equ     16
F_DS    equ     18
F_FL    equ     24

flop:   int     40h
        retf    2
chain:  jmp     far [cs:old13]

int13:  or      dl, dl
        jns     flop
        cmp     dl, [cs:first]
        jb      chain
        push    ds
        push    es
        pusha
        mov     bp, sp
        push    40h
        pop     ds
        cld
        sub     dl, [cs:first]
        mov     bx, ax
        in      al, 0A1h                ; the card is polled: keep its interrupt off
        mov     [cs:pic], al
        or      al, [cs:irqbit]
        out     0A1h, al
        sti
        mov     al, D_SIZE
        mul     dl
        mov     di, ax
        add     di, drives
        mov     al, bh                  ; al = function, dl = drive 0-3
        mov     si, jt
        cmp     dl, [cs:count]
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
out13:  or      byte [bp+F_FL+1], 2     ; interrupts on, as before
        cli
        mov     al, [cs:pic]
        out     0A1h, al
        mov     byte [8Eh], 0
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

; ---- 0 / 0Dh: reset --------------------------------------------------------
f_reset:
        int     40h
f_reset2:
        mov     dx, [cs:port]
        add     dx, 206h
        mov     al, 4
        out     dx, al
        mov     cx, 400h
        loop    $
        mov     al, 8
        out     dx, al
        ; falls into ready: the card needs a moment before its next command

; ---- Wait for the card. Out: ah = 0, or the error with carry ---------------
ready:  mov     ah, 40h                 ; not busy, and ready
        jmp     wt
drq:    mov     ah, 9                   ; not busy, and data or an error
wt:     push    bx
        push    cx
        push    si
        mov     dx, [cs:port]
        add     dx, 7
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

; After a command: status to error code
stat:   call    ready
        jc      stat_x
        mov     ah, 0CCh
        test    al, 20h
        jnz     .err
        shr     al, 1
        mov     ah, 0
        jnc     stat_x
        mov     dx, [cs:port]
        inc     dx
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

; ---- Addresses -------------------------------------------------------------
; CHS from the frame. Out: si:bx = sector, cl = count; carry: error in ah
chs:    mov     cx, [bp+F_CX]
        mov     al, [cs:di+D_HEAD]
        mul     byte [cs:di+D_SPT]
        mov     bx, ax
        mov     al, cl
        and     al, 3Fh
        jz      bad_arg
        dec     ax
        push    ax
        xchg    ch, cl
        shr     ch, 6                   ; cx = cylinder
        mov     ax, bx
        mul     cx
        mov     bx, ax
        mov     si, dx
        mov     al, [bp+F_DX+1]
        mul     byte [cs:di+D_SPT]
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
        ; dx:ax = buffer -> es:di; at most 64 KB in one go
norm:   mov     di, ax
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

; Packet at the caller's ds:si. Out as chs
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
        mov     ax, [es:di+4]
        mov     dx, [es:di+6]
        jmp     norm

; ---- Send C0h/C1h: al = command, si:bx = sector, cl = count ----------------
send:   mov     ah, 0                   ; these take the drive as it is, no A0h
sendx:  mov     ch, al                  ; ah = drive select for drive 0
        push    ax
        call    ready
        pop     ax
        jc      .x
        push    ax
        mov     dx, [cs:port]
        inc     dx
        mov     al, cl                  ; 1F1 = count
        out     dx, al
        inc     dx
        mov     al, bl                  ; 1F2-1F5 = sector number
        out     dx, al
        inc     dx
        mov     al, bh
        out     dx, al
        inc     dx
        mov     ax, si
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        inc     dx
        call    drvsel
        pop     bx                      ; (bx is not needed any more)
        add     al, bh                  ; clears carry
        out     dx, al
        inc     dx
        mov     al, ch
        out     dx, al
.x:     ret

; al = drive number * 16
drvsel: mov     al, [bp+F_DX]
        sub     al, [cs:first]
        shl     al, 4
        ret

; ---- 2 / 42h: read ---------------------------------------------------------
f_xread:
        call    pack
        jmp     f_read.go
f_read: call    chs
.go:    jc      .x
        mov     al, 0C0h
        call    send
        jc      .x
        mov     bl, cl
.next:  call    drq
        jc      .x
        test    al, 8
        jz      stat_j
        mov     dx, [cs:port]
insn:   mov     cx, 256
        nop                             ; 66h for rep insd
        rep     insw
        dec     bl
        jnz     f_read.next
stat_j: jmp     stat
f_read.x: ret

; ---- 3 / 43h: write --------------------------------------------------------
f_xwrite:
        call    pack
        jmp     f_write.go
f_write:
        call    chs
.go:    jc      .x
        mov     al, 0C1h
        call    send
        jc      .x
        mov     bl, cl
        mov     si, di
.next:  call    drq
        jc      .x
        test    al, 8
        jz      stat_j
        mov     dx, [cs:port]
        push    ds
        push    es
        pop     ds
outsn:  mov     cx, 256
        nop
        rep     outsw
        pop     ds
        dec     bl
        jnz     f_write.next
        jmp     stat
f_write.x: ret

; ---- 4 / 44h: verify -------------------------------------------------------
; Drives 0 and 1: the card's verify command (40h, which it only carries out when
; the setup says so). The others can't be named in an LBA command: read them.
f_xver: call    pack
        jmp     f_ver.go
f_ver:  call    chs
.go:    jnc     .on
        cmp     ah, 9                   ; the buffer doesn't matter here
        jne     f_write.x
.on:    call    drvsel
        cmp     al, 10h
        ja      .read
        mov     ax, si
        test    ah, 0F0h
        jnz     .read
        or      ah, 0E0h                ; an ordinary LBA command has everything
        push    ax                      ; one register further on
        mov     ah, al
        mov     al, bh
        mov     si, ax
        mov     bh, bl
        mov     bl, cl
        pop     ax
        mov     al, 40h
        call    sendx
        jc      f_write.x
        jmp     stat
.read:  mov     al, 0C0h
        call    send
        jc      f_write.x
        mov     bl, cl
.next:  call    drq
        jc      f_write.x
        test    al, 8
        jz      .end
        mov     dx, [cs:port]
        mov     cx, 256
.w:     in      ax, dx
        loop    .w
        dec     bl
        jnz     .next
.end:   jmp     stat

; ---- 8, 15h: parameters ----------------------------------------------------
f_parm: mov     cx, [cs:di+D_CYL]
        cmp     cx, 1024
        jb      .c
        mov     cx, 1024
.c:     dec     cx                      ; the last one is kept free, as before
        dec     cx
        xchg    cl, ch
        shl     cl, 6
        or      cl, [cs:di+D_SPT]
        mov     [bp+F_CX], cx
        mov     dh, [cs:di+D_HEAD]
        dec     dh
        mov     dl, [75h]
        mov     [bp+F_DX], dx
        xor     ax, ax
        mov     [bp+F_AX], ax
        ret

f_type: mov     ax, [cs:di+D_TOT]
        mov     dx, [cs:di+D_TOT+2]
        mov     [bp+F_DX], ax
        mov     [bp+F_CX], dx
        mov     word [bp+F_AX], 300h
        jmp     skip

; ---- 41h, 48h: extensions --------------------------------------------------
f_xchk: cmp     word [bp+F_BX], 55AAh
        mov     ah, 1
        jne     f_write.x
        mov     word [bp+F_BX], 0AA55h
        mov     word [bp+F_CX], 1       ; read, write, verify, seek, parameters
        mov     word [bp+F_AX], 2100h
        jmp     skip

f_xparm:
        mov     es, [bp+F_DS]
        mov     si, di
        mov     di, [bp+F_SI]
        cmp     word [es:di], 1Ah
        mov     ah, 1
        jb      f_write.x
        mov     ax, 1Ah
        stosw
        mov     ax, 2                   ; the geometry is valid
        stosw
        mov     ax, [cs:si+D_PCYL]
        call    .dword
        mov     al, [cs:si+D_PHEAD]
        call    .byte
        mov     al, [cs:si+D_PSPT]
        call    .byte
        mov     ax, [cs:si+D_TOT]
        stosw
        mov     ax, [cs:si+D_TOT+2]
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

res_end:

; ==== Hooks in POST and in the setup utility (far, for the utility) =========
; di = IDENTIFY data of the drive. Carry: use LBA (more than 8192 cylinders)
islba:  test    byte [di+99], 2
        jz      .no                     ; clears carry
        cmp     word [di+122], LBAMIN
        cmc
.no:    ret

; IDENTIFY data at di to a setup record at si
h_geo:  call    islba
        jc      .lba
        mov     ax, [di+2]
        mov     [si], ax
        mov     al, [di+6]
        mov     [si+2], al
        mov     al, [di+12]
        mov     [si+3], al
        ret
.lba:   mov     ax, [di+120]
        mov     dx, [di+122]
        cmp     dx, 1000h
        jb      .fits
        mov     ax, 0FFFFh
        mov     dx, 0FFFh
.fits:  call    big
        mov     [si], ax
        mov     [si+2], dx
        ret

; Sectors in dx:ax to cylinders in ax, heads/sectors in dl/dh, over 504 MB
h_big:  cmp     dx, LBAMIN
        jae     big
        mov     bx, 16*63
        div     bx
        mov     dx, 63*256+16
        ret
big:    mov     bx, 255*63
        div     bx
        or      ax, ax                  ; the setup utility takes cylinders as signed
        jns     .ok                     ; (two linked 128 GB drives lose 5 GB)
        mov     ax, 7FFFh
.ok:
        mov     dx, 63*256+255
        ret

; The checksum that tells a changed drive. Differs from the original's for an
; LBA drive, so that a record made by the original ROM is replaced.
h_sum:  lea     bx, [di+2Eh]
.l:     mov     dl, [bx]
        add     al, dl
        ror     dl, cl
        xor     ah, dl
        inc     bx
        loop    .l
        call    islba
        jnc     .x
        not     ah
.x:     ret

; Cylinders to 1024 by doubling the heads: not for an LBA drive.
; The caller goes on with JNA to its exit.
h_shift:
        mov     ax, [si]
        cmp     byte [si+2], 16
        ja      .lba
        cmp     ax, 1024
        ret
.lba:   cmp     ax, ax
        ret

; far entries for the utility
u_geo:  call    h_geo
        retf
u_chs:  call    F_CHS
        retf
u_sum:  call    h_sum
        retf
u_shift: call   h_shift
        retf

; Capacity for the drive page: dx:ax in MB to six characters at ds:bx. The original
; printed a signed 16-bit number in four.
u_cap:  pusha
        mov     byte [bx+6], 0
        mov     di, 5
        mov     bp, 10
.digit: mov     cx, ax
        mov     ax, dx
        xor     dx, dx
        div     bp
        xchg    ax, cx
        div     bp
        add     dl, "0"
        mov     [bx+di], dl
        mov     dx, cx
        dec     di
        or      cx, ax
        jnz     .digit
        jmp     .test
.blank: mov     byte [bx+di], " "
        dec     di
.test:  or      di, di
        jns     .blank
        popa
        retf

blk_end:

; ==== Installer ==============================================================
; Too long for the space above, so it is stored after the setup utility, where the
; utility keeps its variables. POST enters at "start", which copies all of this to
; free RAM in the same segment, out of the utility's way.
        section .inst vstart=INST_AT align=16
start:  pusha
        push    ds
        push    es
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        mov     si, B_GAP
        mov     di, INST_AT
        mov     cx, inst_end - start
        rep     movsb
        pop     es
        pop     ds
        popa
        push    word B_ENTRY            ; the original start of POST
        ret

; Called at the end of POST. In: bp = number of drives, es = 0 =
install:
        mov     ax, [cs:B_PORT]
        mov     ds, [cs:6]
        mov     [3838h], ds             ; for the option ROM's own INT 13h
        mov     [3826h], ax
        mov     [cs:port], ax
        mov     [cs:romseg], ds
        cmp     ax, 1F0h
        je      .pri
        mov     byte [cs:irqbit], 80h
.pri:   mov     ax, [es:4Ch]
        mov     [3834h], ax
        mov     [cs:old13], ax
        mov     ax, [es:4Eh]
        mov     [3836h], ax
        mov     [cs:old13+2], ax
        call    F_NUM                   ; al = first drive number, ah = drives
        mov     [3829h], al
        mov     [382Ah], ah
        mov     [cs:first], ax          ; and count
        mov     al, [cs:hdr]
        mov     [3824h], al
        cmp     al, 32h
        jne     .w16
        mov     word [cs:insn+1], 128
        mov     byte [cs:insn+3], 66h
        mov     word [cs:outsn+1], 128
        mov     byte [cs:outsn+3], 66h
.w16:
        ; the drives: setup record at si, our table at di, option ROM table at bx
        push    es
        push    40h
        pop     ds
        cld
        mov     si, B_REC
        mov     di, drives
        mov     bx, 3800h
        xor     cx, cx                  ; ch = drive * 16, cl = shift counts
.drive: cmp     word [cs:si], 0
        je      .nodrv
        push    cx
        shr     ch, 3
        mov     cl, ch
        mov     al, [cs:si+5]
        shl     al, cl
        pop     cx
        or      cl, al
        mov     ax, [cs:si]
        mov     [cs:di+D_CYL], ax
        mov     ax, [cs:si+2]
        mov     [cs:di+D_HEAD], ax
        call    ident
        cmp     byte [cs:si+2], 0FFh
        jne     .chs
        mov     byte [cs:lba], 1
        call    fdpt
.chs:   add     bx, 16
        add     di, D_SIZE
        add     ch, 16
.nodrv: add     si, 6
        cmp     si, B_REC+24
        jb      .drive
        mov     ds, [cs:6]
        mov     [3825h], cl
        pop     es

        mov     al, [cs:B_MODE]
        cmp     al, 2                   ; "Mainboard INT13"
        je      .none
        cmp     byte [cs:count], 0
        je      .none
        ; "Enhanced INT13" without shadow is code in the option ROM, which knows
        ; no LBA: use it only when every drive is a CHS drive
        and     al, [cs:lba]
        jz      .hook
        mov     byte [cs:B_MODE], 0
.hook:  mov     bp, [cs:6]
        cmp     byte [cs:B_MODE], 1
        jne     .res
        mov     word [es:4Ch], 216h
        mov     [es:4Eh], bp
        ret
.res:   mov     word [es:4Ch], 3834h
        mov     [es:4Eh], bp
        push    cs
        pop     ds
        mov     si, hdr
        mov     cx, res_end
        sub     cx, si
        mov     ax, [es:413h]
        sub     ax, (res_end - hdr + 3FFh) >> 10
        mov     [es:413h], ax
        shl     ax, 6
        sub     ax, B_HDR >> 4
        push    es
        mov     es, ax
        mov     di, si
        rep     movsb
        mov     es, bp
        mov     byte [es:3834h], 0EAh   ; a jump in the option ROM's RAM
        mov     word [es:3835h], int13
        mov     [es:3837h], ax
        pop     es
.none:  ret

; The size of drive ch from the card's own IDENTIFY
ident:  pusha
        push    es
        push    cs
        pop     es
        mov     dx, [cs:port]
        add     dx, 6
        mov     al, ch
        add     al, 0A0h
        out     dx, al
        inc     dx
        mov     al, 0ECh
        out     dx, al
        call    drq
        jc      .x
        mov     si, di
        mov     di, B_PORT+2
        mov     cx, 256
        mov     dx, [cs:port]
        rep     insw
        mov     bx, B_PORT+2
        mov     ax, [cs:bx+2]
        mov     [cs:si+D_PCYL], ax
        mov     al, [cs:bx+6]
        mov     ah, [cs:bx+12]
        mov     [cs:si+D_PHEAD], ax
        mov     ax, [cs:bx+120]
        mov     [cs:si+D_TOT], ax
        mov     ax, [cs:bx+122]
        mov     [cs:si+D_TOT+2], ax
        call    ready
.x:     pop     es
        popa
        ret

; Fixed disk table of an LBA drive, in the option ROM's RAM at bx (INT 41h/46h):
; 1024 x 255 x 63 for programs, 16383 x 16 x 63 for the drive
fdpt:   mov     es, [cs:6]
        mov     ax, [cs:di+D_CYL]
        cmp     ax, 1024
        jb      .c
        mov     ax, 1024
.c:     mov     [es:bx], ax
        mov     [es:bx+12], ax
        mov     word [es:bx+2], 0A0FFh
        mov     byte [es:bx+4], 63
        mov     ax, [cs:di+D_PCYL]
        mov     [es:bx+9], ax
        mov     byte [es:bx+11], 16
        mov     byte [es:bx+14], 63
        push    bx
        push    cx
        mov     cx, 15
        xor     ax, ax
.s:     sub     al, [es:bx]
        inc     bx
        loop    .s
        mov     [es:bx], al
        pop     cx
        pop     bx
        ret


lba:    db      0                       ; 1 when a drive is in LBA mode
inst_end:

        ; table for bios.pl, not kept in the image
        section .tab align=1
        dw      blk_end, inst_end - start, install, h_geo, h_big, h_sum, h_shift, u_geo, u_chs, u_sum, u_shift, u_cap, res_end, int13
