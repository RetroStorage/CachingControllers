; bustime.com - the BIOS's bus16 check, alone: prints the PIT counts for 4096 word writes and
; 4096 dword writes, and what the BIOS would decide. Five runs.
        cpu     386
        org     100h
        mov     ax, cs
        add     ax, 1000h
        mov     es, ax
        mov     bp, 5
.run:   in      al, 61h
        mov     bl, al
        mov     dl, 0
        call    time
        mov     si, ax
        mov     dl, 1
        call    time
        mov     di, ax
        mov     al, bl
        out     61h, al
        mov     ax, si
        call    pdec
        mov     al, ' '
        call    putc
        mov     ax, di
        call    pdec
        mov     dx, m32
        cmp     di, 40
        jb      .say
        mov     ax, si
        shr     ax, 1
        add     ax, si
        jc      .say
        cmp     ax, di
        jae     .say
        mov     dx, m16
.say:   mov     ah, 9
        int     21h
        dec     bp
        jnz     .run
        mov     ax, 4C00h
        int     21h
time:   mov     al, bl
        and     al, 0FCh
        out     61h, al
        mov     al, 0B4h
        out     43h, al
        mov     al, 0
        out     42h, al
        out     42h, al
        mov     al, bl
        and     al, 0FCh
        or      al, 1
        push    di
        mov     di, 8000h
        mov     cx, 1000h
        cli
        out     61h, al
        xor     eax, eax
        or      dl, dl
        jnz     .d
        rep     stosw
        jmp     .e
.d:     rep     stosd
.e:     mov     al, bl
        and     al, 0FCh
        out     61h, al
        sti
        pop     di
        mov     al, 80h
        out     43h, al
        in      al, 42h
        mov     ah, al
        in      al, 42h
        xchg    al, ah
        neg     ax
        ret
pdec:   xor     cx, cx
        mov     bx, 10
.a:     xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .a
.b:     pop     ax
        add     al, '0'
        call    putc
        loop    .b
        ret
putc:   push    dx
        mov     dl, al
        mov     ah, 2
        int     21h
        pop     dx
        ret
m32     db      '  32-bit bus', 13, 10, '$'
m16     db      '  16-bit bus', 13, 10, '$'
