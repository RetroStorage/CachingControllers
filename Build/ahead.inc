; ahead.inc : read ahead. The originals never do.
;
; After three reads in a row, each starting where the last one ended, the card fetches the next sectors
; while the PC is busy with the ones it has. It stays up to 32 sectors (16 KB) ahead.
;
; It runs from the main loop, when no drive command is running or queued and the PC has no new command
; waiting. The PC may still be taking the last read's sectors: then all of them are in the cache, and the
; wait loop here calls the original handler that passes on the next one.
; It reads at most 4 sectors at a time, up to the next multiple of 4, with interrupts blocked, and polls. So
; it never overlaps the rest of the interrupt-driven code. A command the PC sends meanwhile waits for those
; sectors at most. Then it runs as usual, and usually finds its data in the cache.
;
; The last read's buffers are never taken. The card may still be sending them, and when the PC repeats a read,
; the originals send the same buffers again without looking at what is in them now. They are at the end of the
; clean list or marked (touch.inc), so it is enough to take only unmarked ones and to leave RA_LEAVE others.
;
; Sectors past the end of the disk are never asked for: the first time, the card sends the drive an
; IDENTIFY to learn its size.
;
; The including file defines the RA_ names (addresses in this firmware) that aren't here.

RA_RUNS   equ 2                 ; reads that must follow on before it starts, less one
RA_WINDOW equ 32                ; how far ahead, in sectors
RA_CHUNK  equ 4                 ; most sectors per drive command, a power of 2
RA_LEAVE  equ 320               ; clean buffers to leave: a read has 256 sectors at most

RA_EXP    equ RA_RAM            ; dword: the sector (as a tag) after the last read
RA_POS    equ RA_RAM+4          ; dword: the next sector to fetch
RA_RUN    equ RA_RAM+8          ; byte: reads in a row that followed on. Negative after an error
RA_GO     equ RA_RAM+9          ; byte: 1 = there may be something to fetch
RA_LIM    equ RA_RAM+10         ; dword per drive: its size. 0 = not known yet, 1 = never read ahead
RA_BUF    equ 4                 ; the originals' work buffer for IDENTIFY data (0400h), DS = 0030h
RA_ID     equ 100h

; A read command: note where it starts and ends. DX:CX = first sector's tag, [SI+2] = sectors.
ranote: push ax
        push bx
        mov al, [si+2]
        xor ah, ah
        or al, al
        jnz .n
        inc ah                  ; 0 = 256
.n:     cmp cx, [RA_EXP]
        jne .new
        cmp dx, [RA_EXP+2]
        jne .new
        cmp byte [RA_RUN], RA_RUNS
        jge .on
        inc byte [RA_RUN]
        cmp byte [RA_RUN], RA_RUNS
        jl .end
        jmp short .on
.new:   mov byte [RA_RUN], 0
        mov byte [RA_GO], 0
.end:   add ax, cx
        mov [RA_EXP], ax
        mov ax, dx
        adc ax, 0
        mov [RA_EXP+2], ax
        pop bx
        pop ax
        ret
.on:    mov byte [RA_GO], 1
        jmp short .end

; Main loop. Ends with the original code: unblock, and BX = state.
raidle: out 0Ch, ax             ; block again: an event handled just before this may have unblocked them
; First a fix for the originals. When the drive refuses a command, they reset it and mean to send the command
; again, but only did so while the cache held unwritten data. After a failed read the drive refuses the next
; command, so the card hung until the PC reset it.
        mov bx, [RA_CMD]
        cmp bx, byte -1
        je .free
        cmp word [bx+14h], byte 10h
        jne .x
        call RA_RETRY
        jmp .x
.free:  cmp byte [RA_GO], 0
        je .x
        cmp word [RA_DIR], 4    ; the last data went to the PC
        jne .x
        mov ax, [RA_STATE]      ; no read command is waiting for the drive. A read fully in the
        or ax, ax               ; cache leaves its state, 4 or 26h (F2h), behind
        jz .st
        cmp ax, byte 4
        je .st
        cmp ax, byte 26h
        jne .x
.st:    mov al, [RA_HOST]
        and al, 0FCh
        cmp al, 8               ; 8 = a repeated read, 0Ah = something else
        je .x
        cmp word [RA_BLK], 0
        jne .x
        cmp word [RA_BLK2], 0
        jne .x
        cmp byte [RA_MODE], 3   ; cache off
        je .x
        call raport
        test byte [RA_EV], 7Fh  ; all but the timer
        jnz .x
        push es
        pusha
        call rafill
        popa
        pop es
.x:     in ax, 0Ch
        mov bx, [RA_STATE]
        ret

; Cache set-up, at power-on and when the PC changes the cache mode: start afresh.
rainit: push di
        push es
        push ds
        pop es
        mov di, RA_RAM
        mov cx, 13
        xor ax, ax
        cld
        rep stosw
        pop es
        pop di
        mov cx, 4000h           ; the original code
        ret

; Collect the hardware's events in the originals' event word. Reading the port clears them.
raport: in ax, 14h
        and ax, 1FFh
        or [RA_EV], ax
        ret

; Fetch the next few sectors.
rafill: cld
        mov cx, [RA_POS]
        mov dx, [RA_POS+2]
        call raroom
        jc .far
        or ax, ax               ; also when the PC has caught up exactly
        jnz .in
.far:   mov cx, [RA_EXP]        ; the PC has moved on: start after its last sector
        mov dx, [RA_EXP+2]
.in:    call ralim
        mov ax, [bx]
        or ax, [bx+2]
        jnz .skip
        jmp raident
.skip:  call raroom             ; go past what is in the cache already
        jc .done
        cmp ax, RA_WINDOW
        jae .done
        call ralast
        jae .done
        call rafind
        jne .miss
        add cx, byte 1
        adc dx, byte 0
        jmp short .skip
.done:  mov byte [RA_GO], 0     ; until the PC reads on
        mov [RA_POS], cx
        mov [RA_POS+2], dx
.r:     ret
.miss:  mov [RA_POS], cx
        mov [RA_POS+2], dx
        xor bp, bp              ; count the missing ones
.cnt:   inc bp
        add cx, byte 1
        adc dx, byte 0
        test cl, RA_CHUNK-1
        jz .have
        call ralast
        jae .have
        call rafind
        jne .cnt
.have:                          ; BP = sectors. Enough buffers set aside?
        mov cx, bp
        add cx, [RA_NEED]
        sub cx, [RA_SPARE]
        jle .cmd
        add cx, [RA_KEEP]
        mov ax, [A_LIST+8]
        sub ax, cx
        jc .done2
        cmp ax, RA_LEAVE
        jb .done2
        cmp ax, [RA_CLEAN]      ; leave the writes enough, too
        jbe .done2
        call age                ; touch.inc: marked buffers go to the end
        push cx
        xor di, di
        mov es, [A_LIST+2]
.mk:    test byte [es:di+0Fh], 40h
        jnz .mark
        mov es, [es:di+2]
        loop .mk
        pop cx
        push bp
        mov ax, 0Ah
        mov bx, RA_RES
        call A_ALLOC
        pop bp
.cmd:   mov si, RA_BLK+0Ah
        mov ax, bp
        mov ah, 20h
        call rasend
        jc .err
.sec:   mov ah, 60h             ; wait for the drive's interrupt
        call rawait
        jc .hung
        mov cx, 64h             ; the originals wait here too
        loop $
        in al, 4Eh
        test al, 1
        jnz .err
        test al, 8
        jz .err
        mov es, [RA_RES+2]
        xor di, di
        xor bl, bl
        call RA_XFER
        mov ah, 1               ; wait for the drive engine
        call rawait
        jc .hung
        mov al, 40h
        out 06h, al
        dec word [RA_SPARE]     ; the same steps as the originals' read
        mov bx, RA_RES
        call RA_UNLINK
        xor di, di
        mov ax, [RA_POS]
        mov [es:di+0Ah], ax
        mov ax, [RA_POS+2]
        mov [es:di+0Ch], ax
        call RA_INSERT
        mov word [es:di+0Eh], 3
        mov bx, A_LIST
        call RA_APPEND
        add word [RA_POS], byte 1
        adc word [RA_POS+2], byte 0
        dec bp
        jnz .sec
        ret
.done2: mov byte [RA_GO], 0
        ret
.mark:  pop cx                  ; age moves some at a time: go on in the next round
        ret
; The drive gave an error. Leave it to the PC's own read, and stay off for a while: until it reads
; somewhere else, or 60 reads on.
; Reset the drive to clear its error flag: in some cases the originals hang when it is still set.
.err:   mov byte [RA_RUN], -60
        mov dx, [RA_POS+2]
        jmp short raclear
; The drive stopped answering, or doesn't tell its size: reset it, and never read ahead on it again.
.hung:  mov dx, [RA_POS+2]
rahung: call ralim
        mov word [bx], 1
        mov word [bx+2], 0
raclear:
        mov byte [RA_GO], 0
        mov al, dh
        shr al, 4
%ifdef RA_RESET2                ; 2.3 has a routine for each channel
        cmp al, 2
        jae .c2
        jmp RA_RESET
.c2:    jmp RA_RESET2
%else
        jmp RA_RESET
%endif

; BX = address of the drive's size. DX = tag high word.
ralim:  mov bl, dh
        shr bl, 4
        xor bh, bh
        shl bx, 2
        add bx, RA_LIM
        ret

; Compare the sector in DX:CX with the drive's size. AE = past the end.
ralast: push ax
        call ralim
        mov ax, dx
        and ah, 0Fh
        cmp ax, [bx+2]
        jne .r
        cmp cx, [bx]
.r:     pop ax
        ret

; AX = how far DX:CX is ahead of the PC. CF set when it is behind it, or more than the window ahead.
raroom: push dx
        mov ax, cx
        sub ax, [RA_EXP]
        sbb dx, [RA_EXP+2]
        jnz .no
        cmp ax, RA_WINDOW+1
        cmc
        jmp short .r
.no:    stc
.r:     pop dx
        ret

; ZF set when the sector DX:CX is in the cache. Changes AX, BX, ES, DI.
rafind: xor di, di
        mov bx, cx
        shr bx, 4
        mov al, dl
        and al, 3
        shl al, 4
        or bh, al
        shl bx, 1
        mov ax, [bx+RA_HASH]
.l:     cmp ax, byte -1
        je .no
        mov es, ax
        cmp dx, [es:di+0Ch]
        jb .no
        ja .n
        cmp cx, [es:di+0Ah]
        jb .no
        je .hit
.n:     mov ax, [es:di+6]
        jmp short .l
.hit:   mov al, [es:di+0Eh]
        and al, 1
        xor al, 1
        ret
.no:    or al, 1                ; ZF = 0
        ret

; Send command AH for AL sectors at RA_POS. SI = command block. CF = the drive isn't ready.
rasend: mov [si+2], al
        mov [si+7], ah
        mov ax, [RA_POS]
        mov dx, [RA_POS+2]
        mov bl, dh
        shr bl, 4
        xor bh, bh
        and dh, 0Fh
        push dx
        push bx
        call lin2blk
        pop bx
        pop dx
; The originals' own send routine isn't used: it handles waiting events before it writes the command, and
; so could start a new PC command in the middle of this.
.eng:   in ax, 0Ah              ; the drive engine must be free
        or ah, ah
        jnz .eng
        mov al, 40h
        out 06h, al
        mov al, bl              ; drives 2 and 3 are on the second channel
        shr al, 1
        mov [RA_CHAN], al
        out 70h, al
        mov al, [si+1]          ; drive, plus 4 for LBA
        shl al, 4
        or al, 0A0h
        or [si+6], al
        out 4Ch, al
        mov cx, 0FFFFh
.rdy:   in al, 4Eh
        and al, 0F1h
        cmp al, 50h
        je .go
        test al, 1
        jnz .bad
        loop .rdy
.bad:   stc                     ; the originals reset the drive here. Leave that to the PC's next command
        ret
.go:    call raport             ; forget old drive interrupts
        and byte [RA_EV], 9Eh
        mov al, 8
        out 6Ch, al
        mov dx, 44h             ; count, sector, cylinder, head, command
        push si
        inc si
        inc si
        mov cx, 6
.out:   lodsb
        out dx, al
        jmp short $+2
        jmp short $+2
        inc dx
        inc dx
        loop .out
        pop si
        clc
        ret

; Wait for one of the events in AH, and clear it. CF = nothing for about 5 seconds.
rawait: push cx
        push dx
        mov dx, 20
.o:     xor cx, cx
.l:     push ax
        call raport
        test al, 10h            ; the PC resets the card: show it busy at once, as the originals do
        jz .n
        mov al, 80h
        out 1Ah, al
.n:     test byte [RA_EV], 2     ; the PC has taken a sector: the originals send the next one
        jz .h
        pusha
        push es
        xor di, di
        call RA_HOSTEV
        pop es
        popa
.h:     pop ax
        test [RA_EV], ah
        jnz .got
        loop .l
        dec dx
        jnz .o
        stc
        jmp short .r
.got:   not ah
        and [RA_EV], ah
        clc
.r:     pop dx
        pop cx
        ret

; Ask the drive for its size. DX:CX = the sector to fetch next, which gives the drive.
raident:
        mov [RA_POS], cx
        mov [RA_POS+2], dx
        mov si, RA_BLK+0Ah
        mov ax, 0EC01h
        call rasend
        mov dx, [RA_POS+2]
        jc rahung
        mov ah, 60h
        call rawait
        jc rahung
        mov cx, 64h
        loop $
        in al, 4Eh
        test al, 1
        jnz rahung
        test al, 8
        jz rahung
        mov ax, RA_BUF
        out 30h, ax
        in al, 06h
        and al, 0EFh
        or al, 20h
        out 06h, al
        or al, 10h
        out 06h, al
        mov ah, 1
        call rawait
        jc rahung
        mov al, 40h
        out 06h, al
        call ralim
        test byte [RA_ID+49*2+1], 2
        jz .chs
        mov ax, [RA_ID+60*2]
        mov dx, [RA_ID+61*2]
        jmp short .set
.chs:   mov ax, [RA_ID+3*2]
        mul word [RA_ID+6*2]
        mul word [RA_ID+1*2]
.set:   mov cx, ax
        or cx, dx
        jz rahung
        mov [bx], ax
        mov [bx+2], dx
        ret
