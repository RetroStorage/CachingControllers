; i13test.asm - write/read/compare through INT 13h, with and without the LBA functions.
;   I13TEST d[w] [n]   d = drive 0-3 (80h + d), w = write too (DESTROYS THE DRIVE'S DATA)
        cpu 386
        bits 16
        org 100h
        cld
        mov si, 81h
.a:     lodsb
        cmp al, 13
        je near usage
        cmp al, '0'
        jb .a
        sub al, '0'
        or al, 80h
        mov [drv], al
        lodsb
        cmp al, 'w'
        sete [wr]
        ; workspace: 192 KB from CS+1000h, buffers at different offsets
        mov ax, cs
        add ax, 1000h
        mov [bufs], ax
        add ax, 2000h
        mov [bufr], ax
        ; 08h
        mov ah, 8
        mov dl, [drv]
        push es
        int 13h
        pop es
        jc near fail8
        mov [ndrv], dl
        mov al, dh
        mov ah, 0
        inc ax
        mov [heads], ax
        mov al, cl
        and ax, 3Fh
        mov [spt], ax
        mov al, ch
        mov ah, cl
        shr ah, 6
        inc ax
        mov [cyls], ax
        mov si, s_chs
        call pr
        movzx eax, word [cyls]
        call pd
        movzx eax, word [heads]
        call pd
        movzx eax, word [spt]
        call pd
        movzx eax, byte [ndrv]
        call pd
        movzx eax, word [cyls]
        movzx ebx, word [heads]
        mul ebx
        movzx ebx, word [spt]
        mul ebx
        mov [chst], eax
        mov [total], eax
        ; 15h
        mov ah, 15h
        mov dl, [drv]
        int 13h
        mov si, s_15
        call pr
        push dx
        movzx eax, ah
        call pd
        mov ax, cx
        shl eax, 16
        pop ax
        call pd
        ; 41h
        mov ah, 41h
        mov bx, 55AAh
        mov dl, [drv]
        int 13h
        jc .nox
        cmp bx, 0AA55h
        jne .nox
        mov byte [edd], 1
        mov ah, 48h
        mov dl, [drv]
        mov si, par
        int 13h
        jc near fail48
        mov eax, [par+16]
        mov [total], eax
.nox:   mov si, s_edd
        call pr
        movzx eax, byte [edd]
        call pd
        mov eax, [total]
        call pd
        call crlf
        ; past the end: must fail
        cmp byte [edd], 0
        je .noend
        mov eax, [total]
        sub eax, 3
        mov [lba], eax
        mov byte [cnt], 4
        mov ax, [bufr]
        mov [bseg], ax
        mov word [boff], 0
        mov ah, 42h
        call xio
        jnc near failend
        mov byte [cnt], 3
        mov ah, 42h
        call xio
        jc near failio
.noend: mov word [i], 0
main:   call rnd
        and eax, 127
        jz main
        mov [cnt], al
        ; address: anywhere, or near the end / a 128 MB or 8 GB boundary
        call rnd
        mov ecx, eax
        call rnd
        and al, 7
        cmp al, 1
        jne .n1
        and ecx, 7Fh
        mov eax, [total]
        sub eax, 128
        sub eax, ecx
        jmp .set
.n1:    cmp al, 2
        jne .n2
        and ecx, 7Fh
        neg ecx
        and dword [total], -1
        mov eax, 262144
        add eax, ecx
        jmp .set
.n2:    cmp al, 3
        jne .n3
        and ecx, 7Fh
        mov eax, 16777216
        sub eax, ecx
        jmp .set
.n3:    cmp al, 4
        jne .n4
        mov eax, [lba]          ; again near the last one
        and ecx, 63
        add eax, ecx
        jmp .set
.n4:    mov eax, ecx
        xor edx, edx
        mov ebx, [total]
        div ebx
        mov eax, edx
.set:   mov ebx, [total]
        sub ebx, 128
        cmp eax, ebx
        jbe .ok
        jmp main
.ok:    mov [lba], eax
        ; buffer offset: 0..FFFEh, even
        call rnd
        and ax, 0FFFEh
        mov [boff], ax
        call rnd
        mov [how], al
        cmp byte [wr], 0
        je .read
        mov ax, [bufs]
        mov [bseg], ax
        call fill
        mov ah, 1
        call io
        jc near failio
        test byte [how], 8
        jz .read
        mov ah, 2               ; verify
        call io
        jc near failio
.read:  mov ax, [bufr]
        mov [bseg], ax
        ror byte [how], 1       ; maybe another way to read
        call wipe
        mov ah, 0
        call io
        jc near failio
        cmp byte [wr], 0
        je .next
        call comp
        jne near failcmp
.next:  inc word [i]
        test word [i], 63
        jnz .m2
        mov al, '.'
        call pc
.m2:    cmp word [i], N
        jb main
        call crlf
        mov si, s_ok
        call pr
        mov ax, 4C00h
        int 21h
N       equ 600

; AH = 0 read, 1 write, 2 verify, for lba/cnt/bseg:boff
io:     cmp byte [edd], 0
        je .chs
        test byte [how], 1
        jz .lba
        mov edx, [lba]
        add edx, 128
        cmp edx, [chst]
        jae .lba
.chs:   add ah, 2
        push ax
        mov eax, [lba]
        xor edx, edx
        movzx ebx, word [spt]
        div ebx
        mov cl, dl
        inc cl
        xor edx, edx
        mov bx, [heads]
        div ebx
        mov dh, dl
        mov ch, al
        shl ah, 6
        or cl, ah
        pop ax
        mov al, [cnt]
        mov dl, [drv]
        push es
        mov es, [bseg]
        mov bx, [boff]
        int 13h
        pop es
        ret
.lba:   add ah, 42h
xio:    push ax
        mov word [pk], 10h
        movzx ax, byte [cnt]
        mov [pk+2], ax
        mov ax, [boff]
        mov [pk+4], ax
        mov ax, [bseg]
        mov [pk+6], ax
        mov eax, [lba]
        mov [pk+8], eax
        mov dword [pk+12], 0
        pop ax
        mov al, 0
        mov dl, [drv]
        mov si, pk
        int 13h
        ret

; Pattern: per dword, lba of its sector ^ rotated index ^ pass
fill:   call setup
.l:     call want
        call put
        call step
        jnz .l
        ret
wipe:   call setup
        mov eax, 0DEADBEEFh
.l:     call put
        call step
        jnz .l
        ret
comp:   call setup
.l:     call want
        call get
        cmp ebx, eax
        jne .r
        call step
        jnz .l
        cmp al, al
.r:     ret
setup:  mov es, [bseg]
        mov di, [boff]
        movzx ecx, byte [cnt]
        shl ecx, 7
        xor ebp, ebp
        ret
want:   mov eax, ebp
        shr eax, 7
        add eax, [lba]
        mov ebx, ebp
        and ebx, 127
        ror ebx, 7
        xor eax, ebx
        add eax, [i]
        ret
; EAX to, or EBX from, ES:DI. By words: a dword at offset FFFEh is a fault on a 386, and the PC
; BIOS then goes back to it for ever
put:    push es
        push di
        mov [es:di], ax
        ror eax, 16
        call half
        mov [es:di], ax
        ror eax, 16
        pop di
        pop es
        ret
get:    push es
        push di
        mov bx, [es:di]
        ror ebx, 16
        call half
        mov bx, [es:di]
        ror ebx, 16
        pop di
        pop es
        ret
half:   add di, 2
        jnz .r
        push ax
        mov ax, es
        add ax, 1000h
        mov es, ax
        pop ax
.r:     ret
; linear step over a 64 KB offset
step:   inc ebp
        add di, 4
        jnc .s
        mov bx, es
        add bx, 1000h
        mov es, bx
.s:     dec ecx
        ret

rnd:    mov eax, [seed]
        imul eax, eax, 1664525
        add eax, 1013904223
        mov [seed], eax
        bswap_:
        ror eax, 13
        ret

fail8:  mov si, s_f8
        jmp die
fail48: mov si, s_f48
        jmp die
failend: mov si, s_fend
        jmp die
failcmp: push eax
        mov si, s_fcmp
        call pr
        mov eax, ebp
        call pd
        call get
        mov eax, ebx
        call pd
        pop eax
        call pd
        jmp info
failio: push ax
        mov si, s_fio
        call pr
        pop ax
        movzx eax, ah
        call pd
info:   mov si, s_at
        call pr
        mov eax, [i]
        and eax, 0FFFFh
        call pd
        mov eax, [lba]
        call pd
        movzx eax, byte [cnt]
        call pd
        movzx eax, word [boff]
        call pd
        movzx eax, byte [how]
        call pd
        mov si, s_nl
die:    call pr
        mov ax, 4C01h
        int 21h
usage:  mov si, s_use
        jmp die
crlf:   mov si, s_nl
pr:     lodsb
        or al, al
        jz .r
        call pc
        jmp pr
.r:     ret
pc:     push ax
        push dx
        mov dl, al
        mov ah, 2
        int 21h
        pop dx
        pop ax
        ret
pd:     pushad
        mov ebx, 10
        xor cx, cx
.d:     xor edx, edx
        div ebx
        push dx
        inc cx
        or eax, eax
        jnz .d
.p:     pop ax
        add al, '0'
        call pc
        loop .p
        mov al, ' '
        call pc
        popad
        ret
s_chs   db 'CHS+drives ', 0
s_15    db ' 15h ', 0
s_edd   db ' LBA ', 0
s_ok    db 'I13TEST OK', 13, 10, 0
s_f8    db 'I13TEST FAIL 08h', 13, 10, 0
s_f48   db 'I13TEST FAIL 48h', 13, 10, 0
s_fend  db 'I13TEST FAIL past the end', 13, 10, 0
s_fcmp  db 13, 10, 'I13TEST FAIL compare: dword, got, wanted ', 0
s_fio   db 13, 10, 'I13TEST FAIL status ', 0
s_at    db ' at pass, lba, count, offset, how ', 0
s_nl    db 13, 10, 0
s_use   db 'I13TEST d[w]   drive 0-3; w writes over the whole drive', 13, 10, 0
seed    dd 12345678h
drv     db 0
wr      db 0
edd     db 0
ndrv    db 0
heads   dw 0
spt     dw 0
cyls    dw 0
chst    dd 0
total   dd 0
bufs    dw 0
bufr    dw 0
bseg    dw 0
boff    dw 0
lba     dd 0
cnt     db 0
how     db 0
i       dd 0
par     dw 1Eh
        times 32 db 0
pk      times 16 db 0
