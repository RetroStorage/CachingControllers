; Streaming reads for the Tekram / BusLogic 2.0x "Green Cache" firmware.
;
; The original reads everything the PC asked for from the drive into the cache, and
; only then sends it to the PC. Here a sector goes to the PC as soon as it is in the
; cache, while the drive gets its next one.
;
; The chip has one transfer engine for both sides, so the two take turns. One step
; of the original's drive loop is now:
;       wait for the drive's interrupt          (the PC is taking a sector)
;       wait until the PC has its sector, set the engine back to the drive
;       drive -> cache, wait, check for an error (the original's code)
;       cache -> PC: start the next sector the PC is owed
;
; The last sector of a run is never sent here. The original's send loop sends it, once
; the drive has finished without an error. So the PC can't give a new command while
; the drive is still busy with this one, and the original's ending stays as it was.
;
; The PC's place in the data is kept where the original has it: in the registers it
; pushed before the drive loop. At S_FRM: +0 line, +2 sectors left, +4 sector in the
; line (high byte), +6 bucket.

        cpu     286
        bits    16
%include "target.inc"
        org     ORG_STR

        ; routine table for build_tk.pl
        dw      str_init, str_begin, str_wait, str_next, str_fin, end_str

S_FRM   equ     RAM_STR                 ; word: the pushed registers
S_DI    equ     RAM_STR+2               ; word: entry of the drive list being read
S_AHEAD equ     RAM_STR+4               ; word: sectors in the cache the PC hasn't got
S_ENT   equ     RAM_STR+6               ; word: sectors read for this entry
S_CTL   equ     RAM_STR+8               ; byte: engine set-up for the drive
S_HS    equ     RAM_STR+9               ; byte: host status that goes with it
S_ACT   equ     RAM_STR+10              ; byte: 1 = a sector is on its way to the PC
S_DEAD  equ     RAM_STR+11              ; byte: 1 = the PC gave up (reset)
S_LOST  equ     RAM_STR+12              ; byte: 1 = look the PC's cache line up again
S_RDY   equ     RAM_STR+13              ; byte: 1 = the next sector can go at once, from page S_PG
S_PG    equ     RAM_STR+14              ; word

; Before the drive loop. The stack holds: return address, si, bp, cx, bx
str_init:
        mov     byte [V_FIRST], 1       ; as the original
        push    ax
        push    bp
        mov     bp, sp
        lea     ax, [bp+6]
        mov     [S_FRM], ax
        xor     ax, ax
        mov     [S_DI], ax
        mov     [S_AHEAD], ax
        mov     [S_ENT], ax
        mov     [S_ACT], ax             ; and S_DEAD
        mov     [S_LOST], ax            ; and S_RDY
        pop     bp
        pop     ax
        ret

; The drive has accepted a read command for list entry di. When it is the same entry
; again, the first try failed and this is the mirror drive: the sectors it had read
; come once more, perhaps into other cache lines.
str_begin:
        mov     al, [di+1]              ; as the original
        mov     [di], al
        push    ax
        xor     ax, ax
        cmp     di, [S_DI]
        mov     [S_DI], di
        jne     .new
        mov     byte [S_LOST], 1
        mov     ax, [S_ENT]
        sub     [S_AHEAD], ax           ; below zero while they are sectors the PC has
        xor     ax, ax
.new:   mov     [S_ENT], ax
        mov     [S_RDY], al             ; the other channel needs another engine set-up
        pop     ax
        ret

; Wait for the drive's interrupt and data, then let the PC finish its sector, and set the
; engine up for the drive again. Out: al = drive status; carry = the drive gave up.
; What follows the PC's last word is time the engine stands still: keep it short.
str_wait:
        call    F_IRQW
        jc      .slow
        call    F_DRQW
.slow:  pushf
        push    ax
        cmp     byte [S_ACT], 0
        je      .x
        mov     byte [S_ACT], 0
        mov     ax, [S_CTL]             ; al = engine, ah = host status
.pc:    test    byte [R_DONE], 8
        jnz     .done
        test    byte [V_DC], 8
        jz      .pc
.done:  test    byte [V_DC], 8
        jnz     .dead
        mov     [R_HS], ah
        mov     [R_CTL], al
.x:     pop     ax
        popf
        ret
.dead:  mov     byte [S_DEAD], 1        ; the PC's reset: no more for it, but read on
        mov     byte [S_RDY], 0
        mov     byte [R_CTL], 3Eh
        mov     [R_CTL], al
        jmp     .x

; A sector is in the cache. Out: Z when it was the last one of this command.
str_next:
        dec     byte [di]
        jz      .last
        cmp     byte [S_RDY], 0
        je      .slow
        test    byte [V_DC], 8          ; the PC's reset
        jnz     .slow
        mov     al, [V_HSMID]           ; as the original's set-up for a sector to the PC
        mov     [R_HS], al
        mov     byte [R_CTL], 0DEh
        mov     ax, [S_PG]
        cli
        mov     byte [R_COL], 0
        mov     [R_PAGE], ax
        sti
        mov     byte [S_ACT], 1         ; from here on the engine is busy
        inc     word [S_ENT]            ; S_AHEAD: one more, one less
        push    bp
        mov     bp, [S_FRM]
        inc     byte [bp+5]
        dec     word [bp+2]
        call    ready
        pop     bp
.nz:    or      sp, sp                  ; not Z
        ret
.last:  inc     word [S_ENT]
        inc     word [S_AHEAD]
        or      byte [V_READ], 1        ; as the original
        cmp     al, al
        ret

.slow:  inc     word [S_ENT]
        inc     word [S_AHEAD]
        test    byte [V_DC], 8
        jz      .live
        mov     byte [S_DEAD], 1
.live:  cmp     byte [S_DEAD], 0
        jne     .nz
        cmp     word [S_AHEAD], 0
        jle     .nz
        push    bx
        push    cx
        push    dx
        push    si
        push    bp
        mov     bp, [S_FRM]
        cmp     word [bp+2], 1          ; keep the last one
        jbe     .none
        mov     si, [bp]
        mov     cx, [bp+4]
        mov     bx, [bp+6]
        call    place
        or      si, si                  ; not found: can't happen, send nothing
        jz      .keep
        mov     al, ch                  ; also the last one before a line that was cached
        inc     al
        cmp     al, [V_SPL]
        jb      .send
        cmp     word [V_LEFT], 1
        jbe     .keep
.send:  mov     dx, [si+12h]
        add     dl, ch
        mov     al, [R_CTL]
        mov     [S_CTL], al
        mov     al, [R_HS]
        mov     [S_HS], al
        call    F_HSMID
        cli
        mov     byte [R_COL], 0
        mov     [R_PAGE], dx
        sti
        mov     byte [S_ACT], 1
        inc     ch
        dec     word [bp+2]
        dec     word [S_AHEAD]
        mov     [bp+4], cx
        mov     [S_PG], dx
        call    ready
.keep:  mov     [bp], si
        mov     [bp+4], cx
        mov     [bp+6], bx
.none:  pop     bp
        pop     si
        pop     dx
        pop     cx
        pop     bx
        jmp     .nz

; Can the sector after this one go without a further look? bp = S_FRM. Uses al.
ready:  mov     byte [S_RDY], 0
        inc     word [S_PG]
        cmp     word [bp+2], 1
        jbe     .x
        mov     al, [bp+5]
        cmp     al, [V_SPL]             ; the next line may not be known yet
        jae     .x
        inc     al
        cmp     al, [V_SPL]
        jb      .yes
        cmp     word [V_LEFT], 1
        jbe     .x
.yes:   mov     byte [S_RDY], 1
.x:     ret

; The PC's next sector: si, ch, bx as in the original's send loop, but with ch at the
; end of a line when the next line wasn't known yet. si = 0 when it isn't in the cache.
place:  cmp     ch, [V_SPL]
        jb      .in
        xor     ch, ch
        dec     word [V_LEFT]
        inc     bx
        inc     bx
        and     bx, 1FFEh
        jnz     .tag
        inc     word [V_TAG]
.tag:   mov     si, [si+0Ch]
.in:    cmp     byte [S_LOST], 0
        je      .x
        mov     ax, [V_TAG]
        mov     si, [bx+T_HASH]
.look:  or      si, si
        jz      .x
        cmp     [si+10h], ax
        je      .got
        mov     si, [si]
        jmp     .look
.got:   mov     byte [S_LOST], 0
.x:     ret

; After the drive loop, with the registers popped: on to the original's send loop
str_fin:
        cmp     byte [S_DEAD], 0
        jne     .dead
        push    ax
        call    place
        pop     ax
        mov     dx, [si+12h]            ; as the original
        ret
.dead:  pop     ax
        jmp     F_HOSTAB                ; the PC's reset, as in the original's send loop
end_str:
