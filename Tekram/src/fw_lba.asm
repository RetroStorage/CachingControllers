; LBA28 for the Tekram / BusLogic 2.0x "Green Cache" firmware.
;
; One source for every card. build_tk.pl finds each patch site and every
; address below by pattern in the original firmware, writes them to a .inc file,
; assembles this block into the free space after the original code, and points
; the original code at the routines in the table at the start.
;
; A drive is in LBA mode when its setup record holds more than 16 heads: the
; record is then cylinders / 255 heads / 63 sectors, and the drive is spoken to
; with LBA. Records with up to 16 heads work exactly as before.
;
; Drive structure (si): +2 heads, +3 sectors, +4 heads*sectors, +8 drive select
; Task file (di): +2 sector, +3/+4 cylinder, +5 drive/head

        cpu     286
        bits    16
%include "target.inc"
        org     ORG_NEW

        ; routine table for build_tk.pl
        dw      cvt_si, cvt_bx, cvt_siA, cvt_raw, uncvt
        dw      host_main, host_isr, tag, untag
        dw      heads_bx, heads_si, lastsec, minline
        dw      tables, ec_new, fmt_chk
        dw      rng_std, rng_lin
        dw      keepchk, st_save, st_rest
        dw      end_new

        db      'LBA28 V', FW_VER, 0

; ---- Linear sector (dx:ax) to the drive's task file ----------------------
cvt_bx: push    si
        mov     si, bx
        call    cvt_si
        pop     si
        ret

cvt_siA:
        add     di, 10
        call    cvt_si
        sub     di, 10
        ret

cvt_si: cmp     byte [si+2], 16
        ja      .lba
        div     word [si+4]             ; as the original
        mov     [di+3], ax
        mov     ax, dx
        div     byte [si+3]
        or      al, [si+8]
        mov     [di+5], al
        inc     ah
        mov     [di+2], ah
        ret
.lba:   mov     [di+2], ax
        mov     [di+4], dl
        and     dh, 0Fh
        or      dh, [si+8]
        or      dh, 40h
        mov     [di+5], dh
        ret

; B2h/B3h: raw access to a physical drive; si = its setup record, cx = heads*sectors,
; [di+5] already holds the drive select
cvt_raw:
        cmp     byte [si+2], 16
        ja      .lba
        div     cx
        mov     [di+3], ax
        mov     ax, dx
        div     byte [si+3]
        or      [di+5], al
        inc     ah
        mov     [di+2], ah
        ret
.lba:   mov     [di+2], ax
        mov     [di+4], dl
        and     dh, 0Fh
        or      dh, 40h
        or      [di+5], dh
        ret

; Task file back to a linear sector, for the switch to the mirror drive
uncvt:  cmp     byte [si+2], 16
        ja      .lba
        mov     ax, [di+3]
        mul     word [si+4]
        mov     cx, ax
        mov     al, [di+5]
        and     al, 0Fh
        mul     byte [si+3]
        add     ax, cx
        adc     dx, 0
        add     al, [di+2]
        adc     ah, 0
        adc     dx, 0
        sub     ax, 1
        sbb     dx, 0
        ret
.lba:   mov     ax, [di+2]
        mov     dl, [di+4]
        mov     dh, [di+5]
        and     dh, 0Fh
        ret

; ---- The PC's task file to a linear sector --------------------------------
; Out: dx:ax sector, bl = drive * 8 (the caller shifts it to the tag bits).
; 1F6 = A0/B0/C0/D0: CHS on drives 0-3, as before. E0/F0 (or 40/50): LBA on 0/1.
host_isr:
        call    hostlba
        mov     [V_SELI], bl
        shr     bl, 1
        ret
host_main:
        call    hostlba
        mov     [V_SEL], bl
        shr     bl, 1
        ret

; bl = drive * 16; uses ax, cx, dx
hostlba:
        mov     al, [R_DH]
        call    hostdrv
        jc      .lba
        and     al, 0Fh
        xor     bh, bh
        shr     bx, 1
        mul     byte [bx+T_LOG+4]
        add     al, [R_SEC]
        adc     ah, 0
        dec     ax
        mov     cx, ax
        mov     al, [R_CL]
        mov     ah, [R_CH]
        mul     word [bx+T_LOG+6]
        add     ax, cx
        adc     dx, 0
        shl     bx, 1
        ret
.lba:   and     al, 0Fh
        mov     dh, al
        mov     dl, [R_CH]
        mov     al, [R_SEC]
        mov     ah, [R_CL]
        ret

; al = drive/head byte (kept). bx = drive * 16; carry = LBA
hostdrv:
        mov     bl, al
        mov     bh, al
        and     bl, 60h
        cmp     bl, 60h
        je      .lba
        and     bh, 0E0h
        cmp     bh, 40h
        je      .lba
        mov     bl, al
        sub     bl, 0A0h
        and     bx, 00F0h               ; clears carry
        ret
.lba:   mov     bl, al
        and     bx, 0010h
        stc
        ret

; ---- Cache tags -----------------------------------------------------------
; Line number = sector >> [V_SH]. Bucket = its low 12 bits, tag = the next 14.
; The original loses address bits with 16 KB lines (it rotates by 17).
; In dx:ax. Out: si = bucket, ax = tag (the caller adds the drive). Uses cl, dx.
tag:    mov     cl, [V_SH]
        mov     si, ax
        shr     si, cl
        push    dx
        neg     cl
        add     cl, 16
        shl     dx, cl                  ; a count of 16 gives 0
        or      si, dx
        pop     dx
        mov     cl, [V_SH]
        shr     dx, cl                  ; dx:si = line number
        mov     ax, si
        and     si, 0FFFh
        shr     ax, 12
        shl     dx, 4
        or      ax, dx
        ret

; In: ax = tag without the drive, si = cache line. Out: dx:ax = first sector.
untag:  mov     dx, ax
        shr     dx, 4
        shl     ax, 12
        mov     di, [si+14h]
        shr     di, 1
        or      ax, di
        mov     cl, [V_SH]
        shl     dx, cl
        mov     di, ax
        neg     cl
        add     cl, 16
        shr     di, cl
        or      dx, di
        mov     cl, [V_SH]
        shl     ax, cl
        ret

; Bits in a sector number the tags can hold: 26 + [V_SH]. Take a longer line
; than the setup asks for when the largest logical drive needs it.
; Out: bx = line size code. Keeps ax.
minline:
        push    ax
        push    cx
        push    si
        xor     dx, dx
        mov     si, T_CAP+2
        mov     cx, 4
.max:   cmp     dx, [si]
        jae     .next
        mov     dx, [si]
.next:  add     si, 4
        loop    .max
        xor     bx, bx
        shr     dx, 10
.need:  or      dx, dx
        jz      .got
        inc     bx
        shr     dx, 1
        jmp     .need
.got:   mov     al, [V_LINE]
        xor     ah, ah
        cmp     bx, ax
        jae     .done
        mov     bx, ax
.done:  cmp     bx, 4                   ; 8 KB: the setup offers no more, and 16 KB never worked
        jbe     .fits
        mov     bx, 4
.fits:  pop     si
        pop     cx
        pop     ax
        ret

; ---- Set-up of the drives -------------------------------------------------
; Heads - 1 for INITIALIZE DRIVE PARAMETERS and the drive/head register
heads_bx:
        mov     al, [bx+2]
        jmp     heads
heads_si:
        mov     al, [si+2]
heads:  cmp     al, 16
        jbe     .ok
        mov     al, 16
.ok:    dec     al
        ret

; AFh: verify the last sector; si = setup record, di = task file
lastsec:
        mov     al, [si+2]
        cmp     al, 16
        ja      .lba
        dec     al
        or      [di+5], al
        mov     al, [si+3]
        mov     [di+2], al
        mov     ax, [si]
        dec     ax
        mov     [di+3], ax
        ret
.lba:   push    dx
        mul     byte [si+3]
        mul     word [si]
        sub     ax, 1
        sbb     dx, 0
        mov     [di+2], ax
        mov     [di+4], dl
        and     dh, 0Fh
        or      dh, 40h
        or      [di+5], dh
        pop     dx
        ret

; The logical drive tables for the PC side. LBA drives get 16 heads, 63 sectors
; and at most 16383 cylinders for the old CHS commands; T_CAP holds all sectors.
tables: mov     si, EE_LOG
        mov     bx, T_LOG
        mov     di, T_CAP
.next:  mov     ax, [si]
        or      ax, ax
        jz      .skip
        mov     [bx], ax
        mov     cx, [si+2]
        mov     al, cl
        mul     ch
        mov     [bx+2], cl
        mov     [bx+4], ch
        mov     [bx+6], ax
        mul     word [bx]
        mov     [di], ax
        mov     [di+2], dx
        cmp     cl, 16
        jbe     .chs
        mov     word [bx+2], 16         ; 16 heads; +3 isn't used
        mov     word [bx+4], 63
        mov     word [bx+6], 1008
        cmp     dx, 16383*1008 >> 16
        jb      .calc
        ja      .max
        cmp     ax, 16383*1008 & 0FFFFh
        jb      .calc
.max:   mov     ax, 16383
        jmp     .cyl
.calc:  mov     cx, 1008
        div     cx
.cyl:   mov     [bx], ax
.chs:   add     di, 4
        add     bx, 8
.skip:  add     si, 6
        cmp     si, EE_LOG+24
        jb      .next
        ret

; A6h FORMAT TRACK is CHS only: refuse it on an LBA drive
fmt_chk:
        xor     bx, bx
        mov     bl, [R_FEAT]
        and     bl, 3
        shl     bx, 1
        mov     si, bx
        shl     si, 1
        cmp     byte [bx+si+EE_PHYS+2], 16
        ja      .no
        jmp     O_FMT
.no:    jmp     F_ABORT

; ---- IDENTIFY (ECh) for the PC --------------------------------------------
; Jumped to from the original handler once the buffer is open for writing.
%macro  putw    0
        mov     [R_DATA], ax
%endmacro

ec_new: mov     word [R_DATA], 444Ah    ; word 0, as the original
        mov     al, [R_DH]
        call    hostdrv
        mov     di, bx
        shr     di, 2                   ; drive * 4
        shr     bx, 1                   ; drive * 8
        cmp     word [bx+T_LOG], 0
        jne     .there
        jmp     O_ECNONE
.there: cmp     bx, 4*8
        jae     .none
        mov     ax, [bx+T_LOG]          ; 1 cylinders
        putw
        xor     ax, ax                  ; 2
        putw
        mov     al, [bx+T_LOG+2]        ; 3 heads
        putw
        mov     al, [bx+T_LOG+4]
        mov     dx, 238h
        mul     dx
        putw                            ; 4 bytes per track
        mov     ax, 238h
        putw                            ; 5 bytes per sector
        xor     ax, ax
        mov     al, [bx+T_LOG+4]        ; 6 sectors
        putw
        mov     si, O_ECTEXT            ; 7-48: Tekram's text
        mov     cx, 42
.text:  cs lodsw
        xchg    ah, al
        putw
        loop    .text
        mov     ax, 0200h               ; 49: LBA
        putw
        xor     ax, ax                  ; 50
        putw
        mov     ax, 0200h               ; 51 PIO mode 2
        putw
        xor     ax, ax                  ; 52
        putw
        inc     ax                      ; 53: words 54-58 are valid
        putw
        mov     ax, [bx+T_LOG]          ; 54-56
        putw
        xor     ax, ax
        mov     al, [bx+T_LOG+2]
        putw
        mov     al, [bx+T_LOG+4]
        putw
        mov     ax, [bx+T_LOG]          ; 57-58: CHS capacity
        mul     word [bx+T_LOG+6]
        putw
        mov     ax, dx
        putw
        xor     ax, ax                  ; 59
        putw
        mov     ax, [di+T_CAP]          ; 60-61: LBA28 capacity
        mov     dx, [di+T_CAP+2]
        cmp     dx, 1000h
        jb      .fits
        mov     ax, 0FFFFh
        mov     dx, 0FFFh
.fits:  putw
        mov     ax, dx
        putw
        xor     ax, ax
        mov     cx, 194                 ; 62-255
.zero:  putw
        loop    .zero
        jmp     O_ECTAIL
.none:  jmp     O_ECNONE

; ---- Two fixes to the original's line links ---------------------------------
; Out: Z if line si must not be evicted now: the cached line the run ends on
; (as the original), or the line before the one being filled
keepchk:
        cmp     si, [V_KEEP]
        je      .x
        cmp     si, [V_PREV]
.x:     ret

; State of the line links before a read, for a retry on the other drive. The
; original saves V_LINK only. The word at V_SAVE+2 is not used by it.
st_save:
        push    word [V_PREV]
        pop     word [V_SAVE+2]
        mov     al, [V_LINK]
        mov     [V_SAVE], al
        ret
; After this the original takes the lines the failed read had filled off the top of
; the LRU list, down to the first one. When none was filled, and the first one was in
; the cache already, that put recent unwritten lines at the end to be reused, and
; lost their data: skip it.
st_rest:
        mov     al, [V_SAVE]
        mov     [V_LINK], al
        mov     ax, [V_SAVE+2]
        xchg    ax, [V_PREV]
        cmp     ax, [V_PREV]
        jne     .x
        pop     ax                      ; back to the caller of the retry routine
.x:     ret

; ---- Range check ----------------------------------------------------------
; The original reads and writes past the end of a drive without an error. Fail
; such a command with IDNF. The original handler follows the check: its address
; is on the stack.
%macro  std     1
        push    word %1
        jmp     rng_std
%endmacro
        ; entries for the command table, in the order build_tk.pl knows
ent_20: std     O_C20
ent_30: std     O_C30
ent_40: std     O_C40
ent_c0: push    word O_CC0
        jmp     rng_lin
ent_c1: push    word O_CC1

rng_lin:
        mov     al, [R_FEAT]
        xor     ah, ah
        mov     bp, ax
        mov     bl, [R_DH]
        and     bx, 0030h
        mov     al, [R_CNT]
        mov     ah, [R_SEC]
        mov     dl, [R_CL]
        mov     dh, [R_CH]
        or      bp, bp                  ; no sectors: the original would run on
        jz      rng_bad
        jmp     rng
rng_std:
        xor     ax, ax
        mov     al, [R_CNT]
        cmp     al, 1
        rcl     ah, 1
        mov     bp, ax
        call    hostlba
        and     bx, 0030h
rng:    add     ax, bp
        adc     dx, 0
        jc      rng_bad
        shr     bx, 2
        sub     ax, [bx+T_CAP]
        sbb     dx, [bx+T_CAP+2]
        jb      .ok
        or      ax, dx                  ; up to the last sector
        jnz     rng_bad
.ok:    ret                             ; to the original handler
rng_bad:
        pop     ax
        call    F_WAIT                  ; a sector the PC is still sending
        mov     byte [R_HS], 73h
        mov     byte [R_CTL], 3Eh
        mov     byte [R_FEAT], 10h
        mov     [R_TRIG], al
        mov     byte [R_HS], 53h
        jmp     F_MAIN

        align   2, db 0
ents:   dw      ent_20, ent_30, ent_40, ent_c0, ent_c1
end_new:
