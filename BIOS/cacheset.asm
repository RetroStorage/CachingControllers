; cacheset.asm - the BIOS's setup, run from DOS. For the DC420, which has no ROM or EEPROM:
;   CACHESET      the setup screens
;   CACHESET 1    set the cache mode and nothing else: 1 write-back (Turbo), 2 write-through
;                 (Fast), 3 off. For AUTOEXEC.BAT, on a card that can't save its settings.
        cpu     386
        bits    16
        org     100h
        pushf                           ; 386 or later?
        pop     ax
        or      ah, 70h
        push    ax
        popf
        pushf
        pop     ax
        and     ah, 0F0h
        mov     dx, m_386
        jz      say
        js      say
        mov     ax, 1600h               ; not inside Windows: its driver may be using the card,
        int     2Fh                     ; and the two would lose data. MS-DOS mode is fine
        mov     dx, m_win
        test    al, 7Fh
        jnz     say
        mov     ax, cs
        add     ax, 2000h
        mov     dx, m_mem
        cmp     ax, [2]
        ja      say
        mov     si, 81h
.a:     lodsb
        cmp     al, 13
        je      .none
        cmp     al, '1'
        jb      .a
        cmp     al, '3'
        ja      .a
        sub     al, '0'
        jmp     short .go
.none:  mov     al, 0
.go:    mov     [mode], al
        mov     bx, cs
        add     bx, 1000h
        mov     es, bx
        mov     bx, cs
        add     bx, IMGPARA
        mov     [entry+2], bx
        call    far [entry]
        push    cs
        pop     ds
        push    ax
        cmp     al, 1
        mov     dx, m_no
        jb      .ok
        je      .p
        mov     dx, m_ref
        jmp     short .p
.ok:    cmp     byte [mode], 0
        je      .q
        mov     al, [mode]
        add     al, '0'
        mov     [m_set1], al
        mov     dx, m_set
.p:     mov     ah, 9
        int     21h
.q:     pop     ax
        mov     ah, 4Ch
        int     21h
say:    mov     ah, 9
        int     21h
        mov     ax, 4C03h
        int     21h
entry   dw      6, 0
mode    db      0
m_386   db      'Needs a 386 or later.', 13, 10, '$'
m_win   db      'Close Windows first (Start, Shut Down, Restart in MS-DOS mode).', 13, 10, '$'
m_mem   db      'Not enough memory.', 13, 10, '$'
m_no    db      'No Promise cache card found.', 13, 10, '$'
m_ref   db      'The card refused the cache mode.', 13, 10, '$'
m_set   db      'Cache mode '
m_set1  db      '1 set.', 13, 10, '$'
        align   16
image:  incbin  'pcbios.raw'
IMGPARA equ     (image-$$+100h)/16
