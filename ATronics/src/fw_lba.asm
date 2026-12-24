; LBA28 firmware for the ATronics VL-CACHE (DTC 2177A, chip IDEC-2020L), on top of version 4.21.
;
; build_at.pl assembles this file: it holds the whole 32 KB image. AT copies the original up to a
; place and lets the lines behind it replace what is there; the new routines sit in the unused
; space from NEWCODE on. Addresses are those of Disassembly\dtc2177_fw_4.10.lst.
;
; What is new:
; - The PC can use LBA (1F6h bit 6) with 20h/21h/30h/31h/40h/41h and with the card's own B2h/B3h.
; - Drives over 16383/16/63 (8.4 GB) that know LBA are driven with LBA, up to 128 GB. Smaller drives are
;   driven with cylinder, head and sector exactly as before. The settings have the same format.
; - Cache tags of 32 bits. The original's 16 bits end between 8 and 32 GB, with a divide error behind it.
; - IDENTIFY tells the PC what the card can do, not what the drive can do.
; - E7h (FLUSH CACHE) writes everything back.
; - 16-bit transfers copy each sector twice, not five times.
; What was wrong and is corrected: see README.md.

        cpu     186
        bits    16
        org     0

%define FW      "fw_orig.bin"
%assign POS     0
%macro  AT      2                       ; replace from %1 up to, not including, %2
        incbin  FW, POS, (%1)-POS
  %assign POS   %2
%endmacro
%macro  PAD     0
        times   POS-($-$$) nop
%endmacro

; the original's routines
L002B           equ 002Bh               ; record at SI to a geometry table entry at DI
L003E           equ 003Eh
RESERVE0        equ 0136h               ; takes set 0, way 0 out of the LRU chain
WaitNotBusy     equ 02DAh
WaitDriveIrq    equ 02FAh
SelWait         equ 0455h
SendCommand     equ 0484h
StartRun        equ 04F2h
CmdRefuse       equ 056Eh
Done            equ 0588h
DriveOfPc       equ 099Ah
SwapPageBits    equ 0B32h
ScratchToPc     equ 0B48h
ScratchPage     equ 0B4Fh
SaveChip        equ 0BA1h
RestoreChip     equ 0BAEh
CpuStatus       equ 0BECh
AfterToPc       equ 0C3Ch
AfterFromPc     equ 0C55h
ScratchFromPc   equ 0ACBh
PageToPc        equ 0B05h
RecordOf        equ 1150h               ; AX = page word: BX = its dirty record
RecordNow       equ 11ABh               ; BX = dirty record of theSet, wayNo
ResetBus        equ 1A8Dh
WaitEngine      equ 1B8Bh
WaitPc          equ 1BA6h
CompleteLine    equ 12FAh
FromDrive       equ 1CBEh
ToPc            equ 1CD7h
ToPcLast        equ 1CFBh
ReadPastCache   equ 2942h
EndToPc         equ 1D2Ah
FromPcNext      equ 1D65h
ToDrive         equ 1D88h
IsrLater        equ 238Bh
HotfixSaveC     equ 25E3h
HotfixSaveD     equ 25F1h
HotfixLoadC     equ 2575h
HotfixLoadD     equ 25A8h
Unlink          equ 3064h
EndCpuAccess    equ 3165h
WriteOldest     equ 353Eh
DropLine        equ 1AEFh

; the original's variables
lineSecs        equ 0091h
faults          equ 0098h
mode            equ 0099h
scratch         equ 009Ah
keepFlags       equ 01A9h
PutBack         equ 1DCDh
dirtyList       equ 00A2h
setup           equ 00A4h
options         equ 00C0h
options2        equ 00C1h
hostCyls        equ 0104h
hostHeads       equ 0106h
hostSecs        equ 0108h
hostSpc         equ 010Ah
hostStart       equ 0114h
sizeC           equ 0118h
lba             equ 0120h
lineNo          equ 0126h
physStart       equ 0140h
curPhys         equ 0169h
drvRegs         equ 018Fh
select          equ 0191h
physRegs        equ 017Fh
physSel         equ 0181h
isHit           equ 013Bh
PickDrive       equ 238Ch
WriteRun        equ 0DCDh
FillPart        equ 0FE9h
shufPage        equ 0194h
pcSpeed         equ 019Ah
slow16          equ 019Bh
tfSec           equ 01A4h
tfCylHi         equ 01A6h
tfHead          equ 01A7h
tfCmd           equ 01A8h
pcDrive         equ 01AFh
pcHead          equ 01B0h
pcSec           equ 01B1h
pcCyl           equ 01B2h
pcCount         equ 01B4h
pcCmd           equ 01B6h
pending         equ 01B7h
hfFlags         equ 01B8h
hfArea          equ 01BCh
hfAreaC         equ 01BEh
hfCountC        equ 01C2h
hfAreaD         equ 01C4h
hfCountD        equ 01C8h
nSets           equ 01CAh
nWays           equ 01CCh
ofsPages        equ 01CEh
ofsNodes        equ 01D2h
setSize         equ 01D4h
pcReset         equ 01D6h
busy            equ 01D7h
waitTicks       equ 01DEh
theSet          equ 01E6h
wayNo           equ 01E8h
entry           equ 01EAh
page            equ 013Ch
fillPage        equ 0137h
dirtyRecs       equ 0DEDh               ; +8 was a time stamp nobody read: now the high word of the tag
dir             equ 49EDh
MAXLINES        equ 1280

; New variables. C4h-E3h held a table that nobody read; A4h and A9h clear it.
drvCap          equ 00C4h               ; sectors of each drive in LBA mode, else 0 (4 dwords)
hostTot         equ 00D4h               ; sectors of C and D that the PC may use (2 dwords)
pcAddr          equ 00DCh               ; the PC's sector, counted from the start of its drive (dword)
pcLba           equ 00E0h               ; 1 = the PC used LBA
hostLba         equ 00E1h               ; bit 0/1: C/D has a drive in LBA mode
chunk           equ 00E2h               ; sectors of this part of a request past the cache
physLba         equ 00E7h               ; + 8 * drive, free byte in the table of the drives: 1 = LBA mode
buf             equ 4000h               ; 512 bytes in RAM that nothing used
tagHi           equ 4200h
sizeD           equ 4202h
verLeft         equ 4206h
stale           equ 4209h               ; a command was waiting when the PC did the reset
dropped         equ 4208h               ; 1 = the line with the bad sector is out of the cache already

; the chip
cPage           equ 0C000h
cLayout         equ 0C002h
cStatus         equ 0C003h
cEngine         equ 0C004h
cPcWidth        equ 0C006h
cData           equ 0D280h
cTick           equ 0D300h
pcError         equ 0D201h
pcCnt           equ 0D202h
pcSecNo         equ 0D203h
pcCylLo         equ 0D204h
pcCylHi         equ 0D205h
pcDrvHead       equ 0D206h
pcCommand       equ 0D207h

CHS_MAX         equ 16383*16*63

; ===========================================================================
; Patches
; ===========================================================================
        AT      0078h, 0081h            ; AddDrive: size and mode of a drive
        call    AddSize
        PAD
        AT      0264h, 026Bh            ; end of D
        mov     ax, [sizeD]
        mov     dx, [sizeD+2]
        AT      02A2h, 02A5h
        call    NewSetup
        AT      02C9h, 02D3h            ; the sector buffer is always out of the cache now, see EndClear
        PAD
        AT      0332h, 0335h
        jmp     WaitDrq
        AT      04CDh, 04DBh
        jmp     ToRegs
        PAD
        AT      05CAh, 05CBh            ; A0h: version 4.30, 2026-12-23
        db      0F4h
        AT      05CFh, 05D0h
        db      30h
        AT      05D4h, 05D5h
        db      26h
        AT      05D9h, 05DAh
        db      0Ch                     ; the month is not BCD
        AT      05DEh, 05DFh
        db      23h
        ; AAh and ADh without an answer from the drive: the PC was told so twice, and a command it sent in between was lost.
        AT      0A27h, 0A2Eh
        jmp     0A12h
        PAD
        AT      0AA6h, 0AA9h
        jmp     From16
        AT      0AD5h, 0AD8h
        jmp     From16S
        AT      0B16h, 0B19h
        jmp     To16
        AT      0B5Fh, 0B62h
        jmp     To16S
        AT      0C46h, 0C49h
        jmp     After16To
        AT      0C5Fh, 0C62h
        jmp     After16From
        AT      0D39h, 0D40h
        jmp     0D51h
        PAD
        AT      0DD0h, 0DD3h
        call    WriteDrq
        AT      0E00h, 0E04h
        jmp     FromRegs
        PAD
        AT      0EA6h, 0EABh            ; HotfixAdd, sector already in the list: the spare counts from the area
        mov     ax, [si]
        mov     dx, [si+2]
        AT      0F55h, 0F58h
        jmp     HotfixRoom
        AT      0F64h, 0F67h
        jmp     HotfixRoom
        AT      0F9Eh, 0FA1h            ; a remapped sector: the spare may be on the other drive
        call    WriteSpare
        AT      0FDAh, 0FDEh
        call    CurDrive
        PAD
        AT      0FEFh, 0FF2h
        call    FillDrq
        AT      10A7h, 10AAh
        call    FillSpare
        AT      10D3h, 10D7h
        call    CurDrive
        PAD
        AT      1191h, 1194h
        call    CompleteHit
        AT      119Dh, 11A3h            ; three writes of the time stamp
        PAD
        AT      1209h, 120Fh
        PAD
        AT      1225h, 122Bh
        PAD
        AT      123Eh, 1249h
        call    LineOf
        PAD
        AT      1379h, 137Ch
        call    LineLost
        AT      13BBh, 13BEh
        jmp     ReadUncached
        AT      140Ah, 140Ch
        dw      chunk
        AT      1411h, 1413h
        dw      chunk
        AT      14C6h, 14CAh
        call    CurDrive
        PAD
        AT      14F3h, 14F6h
        jmp     WriteUncached
        AT      1597h, 1599h
        dw      chunk
        AT      159Eh, 15A0h
        dw      chunk
        AT      1652h, 1656h
        call    CurDrive
        PAD
        AT      1661h, 1665h
        jmp     WriteChunkEnd
        PAD
        AT      170Dh, 1711h            ; main loop: 40h, 41h
        dw      CmdVerify, CmdVerify
        AT      17EDh, 17EFh            ; B0h
        dw      CmdB0
        AT      185Bh, 185Dh            ; E7h
        dw      CmdFlush
        AT      1865h, 1867h            ; ECh
        dw      CmdIdentify
        AT      1A5Bh, 1A5Dh            ; E7h in the interrupt: later
        dw      IsrLater
        AT      1B42h, 1B46h
        call    DropTag
        PAD
        AT      1BA6h, 1BB7h            ; WaitPc
        jmp     PcDone
        PAD
        AT      1CD7h, 1D2Ah            ; ToPc, ToPcLast
        jmp     SendNext
        times   ToPcLast-($-$$) nop
        jmp     SendLast
        PAD
        AT      1D40h, 1D44h            ; status behind a read
        jmp     EndStatus
        PAD
        AT      1E0Ah, 1E14h            ; the line is gone already. And BX has to stay
        PAD
        AT      1E14h, 1E1Dh
        jmp     PastHit
        PAD
        AT      1E43h, 1E52h            ; the same in the read of a line in the cache
        call    PcDone
        jmp     short 1E52h
        PAD
        AT      1F54h, 1F58h
        call    CurDrive
        PAD
        AT      20D1h, 20D6h
        jmp     ReadDrq
        PAD
        AT      2111h, 2114h            ; ReadMiss, last sector or error
        call    LastToPc
        AT      213Eh, 2145h            ; ... and behind an error or a reset
        call    DropAfter
        PAD
        AT      21BDh, 21C6h            ; the rest of a line can't be read
        call    FillFailed
        PAD
        AT      22B4h, 22C0h            ; IsrRead: a write-back or a fill is running? The jump was missing
        mov     al, [0135h]
        and     al, [0138h]
        inc     al
        jnz     short 22EFh
        PAD
        AT      2301h, 2311h            ; write into the line being filled
        jmp     FillGuard
        PAD
        AT      24C9h, 24DDh            ; HotfixSave: the high word was subtracted from the wrong place
        add     si, 6
        cmp     word [si+2], -1
        jz      short 24DDh
        sub     [si], ax
        sbb     [si+2], dx
        jmp     short 24C9h
        PAD
        AT      2553h, 2558h
        jmp     HotfixStart
        PAD
        AT      25FFh, 2602h
        jmp     DirectWrite
        AT      26AEh, 26B1h
        jmp     DirectRead
        AT      270Bh, 270Eh
        jmp     VerifyRun
        AT      2757h, 2759h
        dw      chunk
        AT      275Eh, 2760h
        dw      chunk
        AT      2813h, 2817h
        call    CurDrive
        PAD
        AT      2820h, 2824h
        jmp     VerifyChunkEnd
        PAD
        AT      285Fh, 2862h
        call    LoadC
        AT      2864h, 2867h
        call    LoadD
        AT      28DBh, 28DEh
        call    NewListC
        AT      28E0h, 28E3h
        call    NewListD
        AT      28E5h, 28E8h
        jmp     PastRead
        AT      2A39h, 2A3Dh
        call    CurDrive
        PAD
        AT      2AF6h, 2AFCh
        call    TagOfWrite
        PAD
        AT      2B5Ah, 2B5Fh
        jmp     RegsToLast
        PAD
        AT      2BDFh, 2BE5h
        jmp     RegsToBad
        PAD
        AT      2C52h, 2C57h            ; reset by the PC: also when a command waits for the main loop
        call    IsBusy
        PAD
        AT      2CA3h, 2CB1h            ; stop the chip only if it works for the PC. A disk transfer goes on
        mov     al, [cEngine]
        and     al, 0Eh
        cmp     al, 0Ch
        jne     short 2CBBh
        PAD
        AT      2CECh, 2D6Eh            ; IntCommand: the PC's registers. The shortened benchmark reads are gone
        call    Parse
        jmp     2D6Eh
        PAD
        AT      2F10h, 2F13h
        call    ClearHigh
        AT      2F22h, 2F28h
        jmp     EndClear
        PAD
        AT      2F29h, 2F2Dh
        jmp     ToLba
        PAD
        AT      2F93h, 2F96h
        jmp     FindLine
        AT      3052h, 3056h
        call    TagOfLookup
        PAD
        AT      3474h, 3479h
        call    ClearReset
        PAD
        AT      34C0h, 34CAh            ; main loop: the same two in the other order, so one of them is always set
        or      byte [busy], 8
        mov     byte [pending], 0
        AT      3548h, 354Ah            ; WriteOldest: are there new hot fix entries? It looked at the wrong byte
        dw      options

; ===========================================================================
; New code
; ===========================================================================
        AT      35B0h, 35B0h
NEWCODE:
        db      'LBA28 V4.30', 0

; ---- Set-up ---------------------------------------------------------------

; A9h: tables as before, then the size of every drive, the start of D, and what the PC may use.
NewSetup:
        call    L003E
        cld
        xor     ax, ax
        mov     di, drvCap
        mov     cx, 10h
        rep     stosw
        mov     si, setup
        xor     bx, bx
.drive: cmp     word [si], 0
        je      .next
        call    ReadCap
        jc      .next
        cmp     dx, CHS_MAX >> 16
        jb      .next
        ja      .lba
        cmp     ax, CHS_MAX & 0FFFFh
        jbe     .next
.lba:   mov     [bx+drvCap], ax
        mov     [bx+drvCap+2], dx
.next:  add     si, 5
        add     bx, 4
        cmp     bx, 10h
        jb      .drive

        mov     si, setup               ; C
        xor     bx, bx
        mov     al, [options2]
        call    PairSize
        jnc     .d
        cmp     word [hostCyls], 0
        je      .d
        mov     [sizeC], ax
        mov     [sizeC+2], dx
        or      byte [hostLba], 1
.d:     mov     si, setup+10            ; D
        mov     bx, 8
        mov     al, [options2]
        shr     al, 2
        call    PairSize
        jnc     .dchs
        cmp     word [hostCyls+8], 0
        je      .dchs
        or      byte [hostLba], 2
        jmp     .dset
.dchs:  mov     ax, [hostSpc+8]
        mul     word [hostCyls+8]
.dset:  mov     [sizeD], ax
        mov     [sizeD+2], dx
        ; falls through

; What the PC may use of C and D: all, or up to the hot fix area. Keeps all registers.
CalcTot:
        pusha
        mov     bx, hostCyls
        mov     di, hostTot
        mov     cl, 4                   ; option bit: hot fix on
.next:  test    [options], cl
        jz      .all
        call    HotfixStart
        jmp     .set
.all:   call    SizeOf
.set:   mov     [di], ax
        mov     [di+2], dx
        add     di, 4
        shl     cl, 1
        add     bx, 8
        cmp     bx, hostCyls+8
        je      .next
        popa
        ret

; BX = geometry of C or D. DX:AX = its sectors.
SizeOf: cmp     bx, hostCyls
        jne     .d
        mov     ax, [sizeC]
        mov     dx, [sizeC+2]
        ret
.d:     mov     ax, [sizeD]
        mov     dx, [sizeD+2]
        ret

; BX = geometry of C or D. DX:AX = start of its hot fix area, from the start of the drive.
HotfixStart:
        cmp     word [bx], 0
        je      .none
        test    byte [hostLba], 1
        jz      .notc
        cmp     bx, hostCyls
        je      .lba
.notc:  test    byte [hostLba], 2
        jz      .chs
        cmp     bx, hostCyls
        jne     .lba
.chs:   push    di
        call    2558h
        pop     di
        ret
.lba:   call    SizeOf                  ; 3 sectors for the list, 254 spares
        sub     ax, 257
        sbb     dx, 0
        ret
.none:  xor     ax, ax
        xor     dx, dx
        ret

; SI = record of a bus's first drive, BX = its number * 4, AL bits 0-1 = 0: the second drive is linked.
; DX:AX = sectors of both, carry = at least one is in LBA mode.
PairSize:
        xor     di, di
        xor     cx, cx
        xor     bp, bp
        and     al, 3
        push    ax
        call    .one
        pop     ax
        or      al, al
        jnz     .end
        add     si, 5
        add     bx, 4
        call    .one
.end:   mov     ax, di
        mov     dx, cx
        shr     bp, 1
        ret
.one:   cmp     word [si], 0
        je      .ret
        mov     ax, [bx+drvCap]
        mov     dx, [bx+drvCap+2]
        push    ax
        or      ax, dx
        pop     ax
        jz      .chs
        mov     bp, 1
        jmp     .add
.chs:   mov     al, [si+2]
        mul     byte [si+3]
        mul     word [si]
.add:   add     di, ax
        adc     cx, dx
.ret:   ret

; In AddDrive. SI = record, BP = entry in the table of the drives. DX:AX = sectors.
AddSize:
        push    di
        mov     di, bp
        call    L002B                   ; AX = sectors per cylinder
        pop     di
        push    bx
        push    ax
        mov     ax, si
        sub     ax, setup
        mov     bl, 5
        div     bl
        shl     al, 2
        xor     ah, ah
        mov     bx, ax
        pop     ax
        mov     byte [bp+3], 0
        mov     dx, [bx+drvCap]
        or      dx, [bx+drvCap+2]
        jz      .chs
        mov     byte [bp+3], 1
        mov     ax, [bx+drvCap]
        mov     dx, [bx+drvCap+2]
        pop     bx
        ret
.chs:   mul     word [si]
        pop     bx
        ret

; IDENTIFY of the drive in the record SI, BX = its number * 4. DX:AX = its LBA sectors; carry = no answer or no LBA.
ReadCap:
        push    bx
        mov     word [drvRegs], 0D000h
        cmp     bl, 8
        jb      .bus
        mov     word [drvRegs], 0D100h
.bus:   mov     ax, 0A0h
        test    bl, 4
        jz      .sel
        mov     al, 0B0h
.sel:   mov     [select], ax
        mov     [tfHead], al
        mov     byte [tfCmd], 0ECh
        mov     di, 100                 ; about 2 seconds; the BIOS has found the drive before
        call    SelWait
        jc      .no
        call    DriveIdent
        jc      .no
        mov     bx, [scratch]
        call    PageToBuf
        call    EndCpuAccess
        mov     byte [cEngine], 3Eh
        pop     bx
        ; The cylinders of the slave on bus 1 share a byte with the ROM address: over 8191 they are cut.
        cmp     bl, 4
        jne     .cap
        mov     ax, [buf+2]
        cmp     ax, 8191
        jbe     .cap
        mov     dl, [buf+6]
        cmp     dl, [si+2]
        jne     .cap
        mov     dl, [buf+12]
        cmp     dl, [si+3]
        jne     .cap
        mov     [si], ax
.cap:   test    byte [buf+99], 2
        jz      .nolba
        mov     ax, [buf+120]
        mov     dx, [buf+122]
        cmp     dx, 0FFFh
        jbe     .ok
        mov     ax, 0FFFFh
        mov     dx, 0FFFh
.ok:    clc
        ret
.no:    pop     bx
.nolba: stc
        ret

; Sends tfCmd = ECh and gets the answer into the sector buffer. Carry = none.
DriveIdent:
        call    SendCommand
        jc      .ret
        call    WaitDriveIrq
        jc      .ret
        call    WaitNotBusy
        jc      .ret
        mov     bp, [drvRegs]
        mov     al, [bp+7]
        test    al, 1
        jnz     .no
        test    al, 8
        jz      .no
        call    FromDrive
        call    ScratchPage
        jmp     WaitEngine
.no:    stc
.ret:   ret

; ---- The cache directory --------------------------------------------------

; In ClearDirectory, for "mov bx,dir": empties the high words of all tags.
ClearHigh:
        mov     bx, dirtyRecs+8
        mov     cx, MAXLINES
.next:  mov     word [bx], 0FFFFh
        add     bx, 10
        loop    .next
        mov     bx, dir
        ret

; End of ClearDirectory. Takes two lines out of the cache: the one with the sector buffer (the original did that
; only with hot fix on), and the one 200h pages behind it, which 16-bit transfers need together with the first.
EndClear:
        mov     word [dirtyList], 9Ch
        mov     byte [isHit], 1
        call    RESERVE0
        mov     ax, 200h
        xor     dx, dx
        div     word [lineSecs]
        xor     dx, dx
        div     word [nWays]
        cmp     ax, [nSets]
        jae     .ret
        mov     cx, dx
        mul     word [setSize]
        add     ax, dir
        add     ax, [ofsNodes]
        shl     cx, 2
        add     ax, cx
        mov     bx, ax
        call    Unlink
        mov     [bx], bx
        mov     [bx+2], bx
.ret:   ret

; Looks line lineNo up in its set. Zero = found. AX = tag (low word), CX = ways left, DI = behind the tag, SI = set.
FindLine:
        push    bx
        mov     ax, [lineNo+2]
        xor     dx, dx
        div     word [nSets]
        mov     cx, ax
        mov     ax, [lineNo]
        div     word [nSets]
        mov     [tagHi], cx
        mov     [theSet], dx
        push    ax
        mov     ax, dx
        mul     word [nWays]
        mov     bx, ax
        shl     ax, 2
        add     bx, ax
        shl     bx, 1
        add     bx, dirtyRecs+8
        mov     ax, [theSet]
        mul     word [setSize]
        add     ax, dir
        mov     di, ax
        mov     si, ax
        pop     ax
        mov     dx, [tagHi]
        mov     cx, [nWays]
.scan:  repne   scasw
        jne     .end
        push    di
        push    bx
        sub     di, si                  ; 2 * way + 2
        add     bx, di
        shl     di, 2
        add     bx, di
        cmp     dx, [bx-10]
        pop     bx
        pop     di
        je      .end
        or      cx, cx
        jnz     .scan
        or      sp, sp                  ; not zero
.end:   pop     bx
        ret

; A way gets its new tag, in IsrWrite.
TagOfWrite:
        mov     [bx], ax
        add     bx, [ofsPages]
        jmp     SetHigh
; The same in LookupLine.
TagOfLookup:
        mov     [wayNo], bx
SetHigh:
        push    ax
        push    bx
        push    dx
        call    RecordNow
        mov     ax, [tagHi]
        mov     [bx+8], ax
        pop     dx
        pop     bx
        pop     ax
        ret

; DropLine: the tag at BX becomes empty.
DropTag:
        mov     word [bx], 0FFFFh
        pusha
        mov     ax, bx
        add     ax, [ofsPages]
        call    RecordOf
        mov     word [bx+8], 0FFFFh
        popa
        ret

; DI = tag, BX = dirty record, BP = set. DX:AX = number of the line on the disk. Runs in the background too, so
; it uses registers only.
LineOf: mov     ax, [bx+8]
        mul     word [nSets]
        mov     cx, ax
        mov     ax, [di]
        mul     word [nSets]
        add     ax, bp
        adc     dx, cx
        ret

; ---- The PC's registers ---------------------------------------------------

; For every PC command: takes the registers, and refuses reads, writes and verifies that don't lie inside the drive
; from the first to the last sector. (The original only looked at the first; a request over the end of C went on in D.)
; Out: AL = command, BX = drive.
Parse:  xor     ax, ax
        mov     al, [pcCnt]
        dec     al
        inc     ax                      ; 0 = 256
        mov     [pcCount], ax
        mov     cl, [pcSecNo]
        mov     al, [pcCylLo]
        mov     ah, [pcCylHi]
        mov     dl, [pcDrvHead]
        mov     ch, dl
        and     ch, 0Fh
        xor     bx, bx
        mov     bl, dl
        shr     bl, 4
        and     bl, 1
        mov     [pcDrive], bl
        push    bx
        shl     bx, 3
        mov     byte [pcLba], 0
        test    dl, 40h
        jnz     .lba
        dec     cl
        mov     [pcSec], cl
        mov     [pcCyl], ax
        mov     [pcHead], ch
        mov     si, ax
        mul     word [bx+hostSpc]
        mov     di, dx
        mov     dx, ax
        mov     al, ch
        mul     byte [bx+hostSecs]
        add     al, cl
        adc     ah, 0
        add     dx, ax
        adc     di, 0
        jmp     .set
.lba:   inc     byte [pcLba]
        mov     dl, cl
        mov     dh, al
        mov     cl, ah
        mov     di, cx
.set:   mov     [pcAddr], dx
        mov     [pcAddr+2], di
        mov     al, [pcCommand]
        mov     [pcCmd], al
        cmp     al, 0B2h
        je      .check
        cmp     al, 0B3h
        je      .check
        cmp     al, 20h
        jb      .end
        cmp     al, 40h
        jb      .check
        cmp     al, 41h
        ja      .end
        test    byte [mode], 8
        jnz     .check
        mov     al, 10h
        jmp     .cmd
.check: cmp     byte [pcLba], 0
        jne     .total
        cmp     si, [bx+hostCyls]
        jae     .bad
        cmp     ch, [bx+hostHeads]
        jae     .bad
        cmp     cl, [bx+hostSecs]
        jae     .bad
.total: shr     bx, 1
        add     dx, [pcCount]
        adc     di, 0
        cmp     di, [bx+hostTot+2]
        jb      .end
        ja      .bad
        cmp     dx, [bx+hostTot]
        jbe     .end
.bad:   xor     al, al
.cmd:   mov     [pcCmd], al
.end:   pop     bx
        ret

; For ChsToLba: the PC's sector in the card's one long range.
ToLba:  xor     bx, bx
        mov     bl, [pcDrive]
        shl     bx, 2
        mov     ax, [bx+hostStart]
        mov     di, [bx+hostStart+2]
        add     ax, [pcAddr]
        adc     di, [pcAddr+2]
        jmp     2F5Ah

; The registers at the end of a command: the last sector.
RegsToLast:
        test    byte [mode], 2
        jnz     .ret
        cmp     byte [pcLba], 0
        jne     .lba
        jmp     2B61h
.lba:   push    dx
        xor     ax, ax
        mov     [pcError], al
        mov     al, [pcCnt]
        mov     [pcCnt], ah
        dec     al
        xor     dx, dx
        add     ax, [pcAddr]
        adc     dx, [pcAddr+2]
        call    LbaRegs
        xor     al, al
        pop     dx
.ret:   ret

; ... or the bad one. DX:AX = sector from the start of the PC's drive, BX = drive * 4.
RegsToBad:
        cmp     byte [pcLba], 0
        jne     .lba
        shl     bx, 1
        div     word [bx+hostSpc]
        jmp     2BE5h
.lba:   call    LbaRegs
        jmp     2C01h

LbaRegs:
        mov     [pcSecNo], al
        mov     [pcCylLo], ah
        mov     [pcCylHi], dl
        and     dh, 0Fh
        and     byte [pcDrvHead], 0F0h
        or      [pcDrvHead], dh
        ret

; ---- The drives -----------------------------------------------------------

; The drive that is selected: SI = its place in the tables * 4. The original remembered it in curPhys, and that was wrong after a detour to
; a spare sector on the other of two linked drives.
CurDrive:
        push    ax
        xor     si, si
.next:  mov     ax, [si+physRegs]
        cmp     ax, [drvRegs]
        jne     .no
        mov     ax, [si+physSel]
        cmp     ax, [select]
        je      .end
.no:    add     si, 4
        cmp     si, 10h
        jb      .next
        mov     si, [curPhys]
.end:   mov     [curPhys], si
        pop     ax
        ret

; DX:AX = sector in the card's range. Fills in the drive's registers.
ToRegs: push    si
        call    CurDrive
        mov     bx, si
        pop     si
        sub     ax, [bx+physStart]
        sbb     dx, [bx+physStart+2]
        shl     bx, 1
        cmp     byte [bx+physLba], 0
        jne     .lba
        div     word [bx+0EAh]
        jmp     04DBh
.lba:   mov     [tfSec], ax             ; and cylinder low
        mov     [tfCylHi], dl
        and     dh, 0Fh
        or      dh, [select]
        or      dh, 40h
        mov     [tfHead], dh
        ret

; The other way: DX:AX = where the drive stopped, in the card's range.
FromRegs:
        push    si
        call    CurDrive
        pop     si
        mov     bp, [drvRegs]
        mov     bx, [curPhys]
        shl     bx, 1
        cmp     byte [bx+physLba], 0
        jne     .lba
        jmp     0E04h
.lba:   shr     bx, 1
        mov     al, [bp+3]
        mov     ah, [bp+4]
        mov     dl, [bp+5]
        mov     dh, [bp+6]
        and     dh, 0Fh
        add     ax, [bx+physStart]
        adc     dx, [bx+physStart+2]
        ret

; Waits for DRQ. AL = status, AH = error register if the error bit is set. Carry = time-out, or an error without data.
; The original took 11 seconds to notice an error without data, and its carry flag was always clear.
WaitDrq:
        push    bp
        mov     word [waitTicks], 0
        mov     bp, [drvRegs]
.wait:  sti
        nop
        cli
        mov     al, [bp+7]
        test    al, 80h
        jnz     .busy
        test    al, 8
        jnz     .drq
        test    al, 1
        jnz     .err
.busy:  cmp     word [waitTicks], 1F4h
        jb      .wait
        and     al, 0FEh
        jmp     .fail
.err:   mov     ah, [bp+1]
.fail:  stc
        jmp     .end
.drq:   test    al, 1                   ; clears carry
        jz      .end
        mov     ah, [bp+1]
.end:   pop     bp
        sti
        ret

; In the write of a run (L0DCD). Nothing to send: back to its caller with "error".
WriteDrq:
        call    WaitDrq
        jnc     .ret
        add     sp, 2
        or      al, 1
        stc
.ret:   ret

; In the fill of a line (L0FE9). The same.
FillDrq:
        call    WaitDrq
        jnc     .ret
        add     sp, 2
        stc
.ret:   ret

; In ReadMiss, for a sector the PC wants.
ReadDrq:
        call    WaitDrq
        jc      .fail
        jmp     20D6h
.fail:  test    al, 1
        jz      .time
        jmp     2111h                   ; the drive's own error and place go to the PC
.time:  jmp     20F4h

; ReadMiss tells the PC about the last sector. With an error the line is dropped before that: the original did it
; behind it, and when the PC's next command came quickly, it dropped that one's line. The bad one stayed in the cache
; as good.
LastToPc:
        mov     byte [dropped], 0
        test    al, 1
        jz      .send
        mov     byte [dropped], 1
        pusha
        mov     bx, [entry]
        call    DropLine
        popa
.send:  jmp     ToPcLast

; Behind the transfer: only after a reset by the PC the line is still there.
DropAfter:
        cmp     byte [dropped], 0
        jne     .ret
        mov     bx, [entry]
        call    DropLine
        cli
.ret:   mov     byte [dropped], 0
        ret

; Waits until the PC has taken or sent a sector. Carry = the PC did a reset. Changes nothing else.
; The original waited for that with interrupts off, so it never noticed a reset. Commands have to stay out here: the next one may
; come before this one is wrapped up.
PcDone: push    ax
        push    cx
        push    dx
        mov     dx, 0FF28h
.reset: cli
        in      ax, dx
        mov     cx, ax
        or      al, 20h                 ; no commands
        out     dx, ax
        sti
        nop
        nop
        cli
        cmp     byte [pcReset], 0
        jne     .broken                 ; the interrupt keeps commands off itself
        mov     ax, cx
        out     dx, ax
        mov     cx, 40
.wait:  test    byte [0E000h], 8        ; clears carry
        jnz     .done
        loop    .wait
        jmp     .reset
.done:  mov     dl, 2Eh                 ; interrupt requests. A reset ends the transfer too: don't start the next sector then
        in      ax, dx
        test    al, 10h
        mov     dl, 28h
        jnz     .reset
        cmp     byte [pcReset], 0       ; clears carry
        je      .end
.broken:
        stc
.end:   pop     dx
        pop     cx
        pop     ax
        ret

; Status and direction for a sector to the PC: AL bit 0 = error AH. From here to the end of PcDone there are no interrupts: the original let
; the reset by the PC in between the two lines, and after an error the PC's next command.
SendNext:
        test    al, 1
        jz      .ok
        mov     [pcError], ah
        cli
        mov     ah, [01D8h]
        jmp     .set
.ok:    cli
        mov     ah, [01D9h]
.set:   call    NotAfterReset
        mov     [cStatus], ah
        mov     byte [cEngine], 0DCh
        ret
SendLast:
        test    al, 1
        jz      .ok
        call    2BB1h                   ; RegsToBad
        call    ResetBus
        cli
        mov     ah, [01DAh]
        jmp     .set
.ok:    call    2B5Ah                   ; RegsToLast
        cli
        mov     ah, [01DBh]
.set:   and     ah, 0EFh
        call    NotAfterReset
        mov     [cStatus], ah
        mov     byte [cEngine], 0DDh
        ret
; AH = 0 when a reset by the PC is waiting: then nothing goes out.
NotAfterReset:
        push    ax
        push    dx
        mov     dx, 0FF2Eh
        in      ax, dx
        test    al, 10h
        pop     dx
        pop     ax
        jz      .ret
        xor     ah, ah
.ret:   ret

; The status at the end of a read, but not after a reset: the PC would take the card for ready.
EndStatus:
        push    ax
        push    dx
        mov     dx, 0FF2Eh
        in      ax, dx
        pop     dx
        test    al, 10h
        jnz     .no
        cmp     byte [pcReset], 0
        jne     .no
        mov     al, [cStatus]
        jmp     1D44h
.no:    pop     ax
        jmp     1D57h

; A line that was only written in part is completed for a read. If that fails, the line is gone; the original gave the PC
; what was in the memory, without an error.
CompleteHit:
        call    CompleteLine
        call    RecordNow
        cmp     word [bx+8], 0FFFFh
        jne     .ok
        add     sp, 2
        pop     bp
        pop     di
        pop     bx
        sti
        stc
        ret
.ok:    clc
        ret

; The original lost the carry flag here, and went on with a command that had ended with an error.
PastHit:
        call    ReadPastCache
        pushf
        and     byte [faults], 7Fh
        popf
        ret

; A line that couldn't be filled is dropped, and what the PC wrote into it goes to the drive before. The PC may have written up to the end
; of the line while it was being filled. Then the last sector is in RAM, and its page is used for what the drive sent. The original put it
; back only when the fill had worked: else the drive got something else.
LineLost:
        pusha
        mov     al, [keepFlags]
        and     al, 3
        cmp     al, 3
        jne     .drop
        cli
        call    PutBack
.drop:  mov     byte [keepFlags], 0
        popa
        jmp     DropLine

; A write into a line that is being filled: the fill must not put the old sectors over it. The original left that out with write through.
FillGuard:
        mov     ax, [page]
        cmp     [fillPage], ax
        jne     .no
        jmp     2311h
.no:    test    byte [options], 2
        jnz     .wt
        jmp     2347h
.wt:    jmp     2386h

; BP = the line. Commands are allowed again; the original set the mask that was saved last, and that could be an old one.
FillFailed:
        cli
        mov     bx, bp
        call    LineLost
        cmp     byte [pcReset], 0
        jne     .ret
        mov     dx, 0FF28h
        in      ax, dx
        and     al, 0DFh
        out     dx, ax
.ret:   ret

; Interrupt "reset by the PC". Zero = nothing to break off. The original forgot a command that the interrupt had taken but
; the main loop hadn't started: that one then went on after the reset, and the card hung with the next.
; The same for a command that came just before the reset and hasn't got its interrupt yet.
IsBusy: mov     dx, 0FF2Eh              ; interrupt requests
        in      ax, dx
        and     al, 20h
        mov     [stale], al
        or      al, [busy]
        or      al, [pending]
        ret

; The main loop is done with everything from before the reset. A command that is still waiting is from then too: it gets its
; interrupt, which ignores it. (The PC can't send a new one yet, the card is still busy.)
ClearReset:
        cmp     byte [stale], 0
        je      .old
        mov     dx, 0FF28h
        in      ax, dx
        push    ax
        and     al, 0DFh
        out     dx, ax
        sti
        nop
        nop
        nop
        cli
        pop     ax
        or      al, 20h
        out     dx, ax
        mov     byte [stale], 0
.old:   ; The line of that command may have its new tag already, but not all of its data. The original left it so.
        cmp     byte [isHit], 0
        jne     .clear
        mov     bx, [entry]
        test    byte [bx], 1
        jnz     .part
        call    DropLine
        jmp     .clear
.part:  or      byte [bx], 2            ; what the PC hasn't written comes from the drive
.clear: cli
        mov     byte [isHit], 1
        mov     byte [pcReset], 0
        mov     dx, 0FF2Eh              ; is there a new command already? Then its registers have to stay
        in      ax, dx
        test    al, 20h
        jnz     .new
        ret
.new:   add     sp, 2
        mov     byte [cEngine], 3Fh
        call    351Fh                   ; the status bytes
        mov     dx, 0FF28h
        in      ax, dx
        and     al, 0DFh
        out     dx, ax
        jmp     3464h

; One sector to or from its spare, at DX:AX. The original took it for granted that this is on the same drive.
WriteSpare:
        push    word [drvRegs]
        push    word [select]
        call    PickDrive
        call    WriteRun
        jmp     Spare
FillSpare:
        push    word [drvRegs]
        push    word [select]
        call    PickDrive
        call    FillPart
Spare:  pop     word [select]
        pop     word [drvRegs]
        ret

; ---- 16-bit data for the PC -----------------------------------------------
; The chip keeps such a sector in another order, spread over the page and the one 200h behind it. The original did this
; in place: 1 KB out, 512 bytes in, transfer, 1 KB back. Here a reserved pair of pages is used, so nothing has to be
; saved. It's page 3 of the buffer line: pages 0-2 belong to the hot fix lists, which may be on their way to the disk.

; Page BX of the cache memory to buf. Keeps all registers.
PageToBuf:
        pusha
        call    CpuStatus
        mov     byte [cEngine], 0FEh
        mov     byte [cLayout], 80h
        mov     [cPage], bx
        call    ReadBuf
        popa
        ret

ReadBuf:
        mov     di, buf
        mov     cx, 40h
.next:
%rep 4
        mov     al, [cData]
        mov     ah, [cData]
        stosw
%endrep
        loop    .next
        ret

; BX = the reserved page in the 16-bit order.
Page16: mov     bx, [scratch]
        add     bx, 3
        jmp     SwapPageBits

; buf to the reserved page. Out: BX = that page.
BufTo16:
        mov     byte [cPcWidth], 0
        call    Page16
        call    CpuStatus
        mov     byte [cEngine], 0BEh
        mov     byte [cLayout], 0
        mov     [cPage], bx
        mov     si, buf
        mov     cx, 40h
.next:
%rep 4
        lodsw
        mov     [cData], al
        mov     [cData], ah
%endrep
        loop    .next
        ret

; Page BX to the PC.
To16S:  pusha
        mov     bx, [scratch]
        jmp     To16.go
To16:   pusha
.go:    pushf
        cli
        call    SaveChip
        call    PageToBuf
        call    SendBuf
        popf
        popa
        ret

; buf to the PC. The chip is as SaveChip saved it.
SendBuf:
        call    BufTo16
        call    RestoreChip
        mov     dx, 0FF2Eh              ; not if the PC has just done a reset
        in      ax, dx
        test    al, 10h
        jnz     .ret
        mov     byte [cLayout], 0
        mov     [cPage], bx
.ret:   ret

; Behind that. The caller's flags are on the stack.
After16To:
        push    ax
        mov     al, [pcSpeed]
        mov     [cPcWidth], al
        pop     ax
        popf
        ret

; Data from the PC for page BX.
From16S:
        pusha
        mov     bx, [scratch]
        jmp     From16.go
From16: pusha
.go:    mov     [shufPage], bx
        mov     byte [cPcWidth], 0
        call    Page16
        mov     byte [cLayout], 0
        mov     [cPage], bx
        popa
        ret

; Behind that: the sector goes where it belongs. Not after a reset by the PC, then it isn't complete.
After16From:
        popf
        pushf
        jc      After16To
        pusha
        cli
        call    SaveChip
        call    Page16
        call    CpuStatus
        mov     byte [cEngine], 0FEh
        mov     byte [cLayout], 0
        mov     [cPage], bx
        call    ReadBuf
        mov     al, [pcSpeed]
        mov     [cPcWidth], al
        call    CpuStatus
        mov     byte [cEngine], 0BEh
        mov     bx, [shufPage]
        mov     byte [cLayout], 80h
        mov     [cPage], bx
        mov     si, buf
        mov     cx, 100h
.next:  mov     [cTick], cl             ; as the original did here
        lodsw
        mov     [cData], al
        mov     [cData], ah
        loop    .next
        call    RestoreChip
        popa
        popf
        ret

; ---- Commands -------------------------------------------------------------

; E7h: writes everything back.
CmdFlush:
        mov     ax, [dirtyList]
        cmp     ax, 9Ch
        je      .last
        call    WriteOldest
        jmp     CmdFlush
.last:  call    WriteOldest             ; hot fix lists
        jmp     Done

; ECh. The drive's own answer, with what the card does with it: its geometry and size, LBA, and nothing the card doesn't pass on.
CmdIdentify:
        xor     bx, bx
        mov     bl, [pcDrive]
        shl     bx, 2
        mov     ax, [bx+hostTot]
        or      ax, [bx+hostTot+2]
        jz      .none
        call    DriveOfPc
        mov     byte [tfCmd], 0ECh
        call    DriveIdent
        jnc     .have
.none:  jmp     CmdRefuse
.have:  mov     bx, [scratch]
        call    PageToBuf
        xor     bx, bx
        mov     bl, [pcDrive]
        shl     bx, 2
        mov     ax, [bx+hostTot]
        mov     dx, [bx+hostTot+2]
        cmp     dx, 0FFFh
        jbe     .size
        mov     dx, 0FFFh
        mov     ax, 0FFFFh
.size:  mov     [buf+120], ax
        mov     [buf+122], dx
        shl     bx, 1
        mov     cx, [bx+hostCyls]       ; cylinders: what the BIOS chose, less a hot fix area
        cmp     dx, [bx+hostSpc]
        jae     .cyl
        div     word [bx+hostSpc]
        cmp     ax, cx
        jae     .cyl
        mov     cx, ax
.cyl:   cmp     cx, 16383
        jbe     .geo
        mov     cx, 16383
.geo:   mov     [buf+2], cx
        mov     [buf+108], cx
        xor     ax, ax
        mov     al, [bx+hostHeads]
        mov     [buf+6], ax
        mov     [buf+110], ax
        mov     al, [bx+hostSecs]
        mov     [buf+12], ax
        mov     [buf+112], ax
        mov     ax, [bx+hostSpc]
        mul     cx
        mov     [buf+114], ax
        mov     [buf+116], dx
        xor     ax, ax
        mov     [buf+94], ax            ; no READ/WRITE MULTIPLE
        mov     [buf+96], ax            ; no 32-bit data with the standard commands
        mov     [buf+118], ax
        mov     [buf+100], ax
        and     word [buf+98], 0F0FFh   ; no DMA, no IORDY
        or      word [buf+98], 0200h    ; LBA
        and     word [buf+106], 0FFF9h
        or      word [buf+106], 1       ; words 54-58 are valid
        mov     di, buf+124             ; DMA modes, command sets, 48-bit size, checksum: none
        mov     cx, 194
        rep     stosw
        xor     al, al
        call    ToPcLast
        mov     byte [pcError], 0
        cli
        call    SaveChip
        call    SendBuf
        call    WaitPc
        call    EndToPc
        mov     al, [pcSpeed]
        mov     [cPcWidth], al
        sti
        ret

; B0h: the texts for the setup utility. One page at a time; the original put all 20 sectors into the cache memory,
; over lines that were in use.
CmdB0:  call    EndCpuAccess
        test    byte [mode], 2
        jnz     .go
        jmp     CmdRefuse
.go:    mov     cl, [pcSecNo]
        mov     si, 5800h
.sector:
        push    cx
        call    CpuStatus
        mov     byte [cEngine], 0BEh
        call    ScratchPage
        mov     cx, 100h
.word:  cs lodsw
        mov     [cData], al
        mov     [cData], ah
        loop    .word
        pop     cx
        xor     al, al
        dec     cl
        jnz     .more
        call    ToPcLast
        jmp     .send
.more:  call    ToPc
.send:  call    ScratchPage
        call    WaitPc
        jc      .end
        or      cl, cl
        jnz     .sector
.end:   jmp     EndToPc

; ---- Past the cache -------------------------------------------------------
; The original kept the count in a byte: 256 sectors were none, and the PC waited for ever. Now 128 at a time.

NextChunk:
        cmp     ax, 128
        jbe     .set
        mov     ax, 128
.set:   mov     [chunk], ax
        ret

ReadUncached:
        call    2F29h                   ; ChsToLba
.next:  mov     byte [tfCmd], 20h
        mov     ax, [pcCount]
        call    NextChunk
        call    13F8h
        jc      .end
        cmp     word [pcCount], 0
        jne     .next
.end:   ret

WriteUncached:
        mov     byte [tfCmd], 30h
        mov     ax, [pcCount]
        call    NextChunk
        jmp     1585h
WriteChunkEnd:
        test    al, 1
        jnz     .end
        cmp     word [pcCount], 0
        jne     WriteUncached
.end:   shl     al, 1
        and     al, 2
        jmp     1665h

CmdVerify:
        mov     byte [cEngine], 3Eh
        call    2F29h
        mov     ax, [pcCount]
        mov     [verLeft], ax
VerifyNext:
        mov     byte [tfCmd], 40h
        mov     ax, [verLeft]
        call    NextChunk
        sub     [verLeft], ax
        jmp     2745h
VerifyChunkEnd:
        test    al, 1
        jnz     .end
        cmp     word [verLeft], 0
        jne     VerifyNext
.end:   shl     al, 1
        and     al, 2
        jmp     2824h

; Sends the command for CL sectors at lba and moves lba on. CH = sectors.
RunStart:
        mov     ch, cl
        xor     cl, cl
        call    StartRun
        jc      .ret
        add     [lba], ch
        adc     byte [lba+1], 0
        adc     word [lba+2], 0
        clc
.ret:   ret

; Reads CL sectors for the PC through the sector buffer. Carry = error; the PC knows it then.
; (On errors without data the original left the PC waiting.)
DirectRead:
        call    RunStart
        jc      .time
.sector:
        call    WaitDriveIrq
        jc      .time
        call    WaitDrq
        jc      .fail
        call    FromDrive
        call    ScratchPage
        call    WaitEngine
        jc      .time
        test    al, 1
        jnz     .last
        dec     word [pcCount]
        jz      .last
        call    ToPc
        jmp     .send
.fail:  test    al, 1
        jnz     .last
.time:  call    ResetBus
        mov     ax, 0459h
.last:  call    ToPcLast
.send:  call    ScratchToPc
        call    WaitPc
        call    EndToPc
        call    AfterToPc
        jc      .reset
        shr     al, 1
        jc      .ret
        dec     ch
        jnz     .sector
.ret:   ret
.reset: call    ResetBus
        stc
        ret

; The same into page BX of a line that was given up, DI = sectors the PC still wants.
PastRead:
        call    RunStart
        jc      .time
.sector:
        call    WaitDriveIrq
        jc      .time
        call    WaitDrq
        jc      .fail
        call    FromDrive
        mov     byte [cLayout], 80h
        mov     [cPage], bx
        call    WaitEngine
        jc      .time
        test    al, 1
        jnz     .last
        dec     di
        jz      .last
        call    ToPc
        jmp     .send
.fail:  test    al, 1
        jnz     .last
.time:  call    ResetBus
        mov     ax, 0459h
.last:  call    ToPcLast
.send:  call    PageToPc
        call    WaitPc
        call    EndToPc
        call    AfterToPc
        jc      .reset
        shr     al, 1
        jc      .ret
        inc     bx
        dec     ch
        jnz     .sector
.ret:   ret
.reset: call    ResetBus
        stc
        ret

; Writes CL sectors. The first one is in the sector buffer already, and so is the next one after that when it returns.
; (The original didn't fetch it when a request went on on another drive or behind a remapped sector, and it didn't wait
; for the last sector's result.) Carry, AL bit 0, AH = error.
DirectWrite:
        call    RunStart
        jc      .time
.sector:
        call    WaitDrq
        jc      .fail
        call    ToDrive
        call    ScratchPage
        call    WaitEngine
        jc      .time
        call    WaitDriveIrq
        jc      .time
        mov     bp, [drvRegs]
        mov     al, [bp+7]
        mov     ah, [bp+1]
        test    al, 1
        jnz     .err
        dec     word [pcCount]
        jz      .ok
        call    FromPcNext
        call    ScratchFromPc
        call    WaitPc
        call    AfterFromPc
        jc      .time
        dec     ch
        jnz     .sector
.ok:    clc
        ret
.fail:  test    al, 1
        jnz     .err
.time:  mov     ax, 0401h
.err:   stc
        ret

VerifyRun:
        call    RunStart
        jc      .time
        call    WaitDriveIrq
        jc      .time
        mov     bp, [drvRegs]
        mov     al, [bp+7]
        mov     ah, [bp+1]
        test    al, 1
        jnz     .err
        ret
.time:  mov     ax, 0401h
.err:   stc
        ret

; ---- Hot fix --------------------------------------------------------------

; No room for more than 253 bad sectors: then it's as without hot fix. The original wrote on behind the list.
HotfixRoom:
        mov     si, [hfArea]
        cmp     word [si+4], 253
        jae     .full
        jmp     0E3Ah
.full:  jmp     0F67h

; B1h, 0 and 1: hot fix may go on or off with that, so the PC's part of the drive changes.
LoadC:  call    HotfixLoadC
        jmp     LoadD.tot
LoadD:  call    HotfixLoadD
.tot:   pushf
        call    CalcTot
        popf
        ret

; B1h, 2 and 3: a new list. The original only knew where after a 0 or 1; without, it wrote to sector 0.
NewListC:
        mov     bx, hostCyls
        call    HotfixStart
        mov     [hfAreaC], ax
        mov     [hfAreaC+2], dx
        mov     word [hfCountC], 0
        jmp     HotfixSaveC
NewListD:
        mov     bx, hostCyls+8
        call    HotfixStart
        add     ax, [sizeC]
        adc     dx, [sizeC+2]
        mov     [hfAreaD], ax
        mov     [hfAreaD+2], dx
        mov     word [hfCountD], 0
        jmp     HotfixSaveD

checksum:
        db      0                       ; build_at.pl makes the sum of all bytes 0
NEWEND:
        times   5000h-($-$$) db 0
  %assign POS   5000h
        AT      8000h, 8000h
