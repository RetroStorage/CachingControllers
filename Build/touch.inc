; touch.inc : keep data that is read again in the cache.
;
; The clean buffers are on a list, and new data takes the buffers at its head. The originals move
; a buffer to the tail when it is written, or read together with sectors that weren't in the
; cache. A read that was fully in the cache left it where it was, so a FAT or directory sector
; was thrown out as soon as one cache size of other data had gone by, however often it was read.
;
; A cached read now only marks its buffers: bit 14 of the flags word (+0Eh), which the originals
; don't use. When buffers are taken from the list, the marked ones lose the mark and go to the
; tail instead. Moving them right after the read doesn't work: a fast PC sends the next command
; meanwhile, the interrupts nest, and the card's 250-byte stack overflows.
;
; The including file defines A_LIST (the clean list), A_MOVE (the original "move to the tail")
; and A_ALLOC (the original "take CX buffers from the clean list").

; Cached read by F2h: ES = buffer, SI = its table entry
hitf2:  mov [si+4], es          ; the original code
        or byte [es:di+0Fh], 40h
        mov ax, [es:di]
        ret

; Cached read by 2xh: the first sector, then each of the others
hit1:   or byte [es:di+0Fh], 40h
        sub ch, ch              ; the original code
        mov cl, [si+2]
        ret
hitn:   or byte [es:di+0Fh], 40h
        mov [si+4], es          ; the original code
        add si, byte 10h
        ret

; Take CX buffers. Interrupts are blocked here.
alloc:  call age
        push bp                 ; the original code
        sub sp, byte 8
        jmp A_ALLOC+4

; An F3h write takes AX buffers from the clean list itself, and up to 64 more afterwards.
f3take: push cx
        mov cx, ax
        add cx, byte 64
        call age
        pop cx
        mov bx, [A_LIST+2]      ; the original code
        ret

; Give marked buffers a second chance, until CX unmarked ones are at the head of the list.
; At most 128 steps more than that, to keep the time with interrupts blocked short.
age:    push ax
        push bx
        push cx
        push dx
        push di
        push es
        mov dx, cx
        add cx, 128
        xor di, di
        mov es, [A_LIST+2]
.l:     mov ax, es
        inc ax
        jz .done                ; 0FFFFh: end of the list
        test byte [es:di+0Fh], 40h
        jz .keep
        and byte [es:di+0Fh], 0BFh
        push word [es:di+2]     ; the next one
        mov bx, A_LIST
        call A_MOVE
        xor di, di
        pop es
        jmp short .n
.keep:  dec dx
        jle .done
        mov es, [es:di+2]
.n:     loop .l
.done:  pop es
        pop di
        pop dx
        pop cx
        pop bx
        pop ax
        ret
