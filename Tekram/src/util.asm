; Takes the place of the setup utility's own copy of the C/H/S search: calls the
; host BIOS's routines, which sit B_DELTA paragraphs below this code segment.
        cpu     286
        bits    16
%include "bios.inc"
        org     U_ORG
t_chs:  push    word U_CHS              ; first: the utility calls the old address
        jmp     short far_
t_sum:  push    word U_SUM
        jmp     short far_
t_shift: push   word U_SHIFT
        jmp     short far_
t_cap:  push    word U_CAP
        jmp     short far_
t_geo:  push    word U_GEO
far_:   pop     word [cs:ptr_]
        push    ax
        mov     ax, cs
        sub     ax, B_DELTA
        mov     [cs:ptr_+2], ax
        pop     ax
        call    far [cs:ptr_]
        ret
ptr_:   dd      0
        dw      t_geo, t_sum, t_shift, t_chs, t_cap   ; not kept
