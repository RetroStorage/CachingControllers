; Promise DC4030VL firmware (board type 40h, P43102), patched for LBA up to 128 GB.
;
; This is the DC4030VL-1's 2.3 code with the older DC4030VL's board set-up from 1.2.
; 1.2 itself has interrupt bugs that hang the card or return old data under load, and
; Promise fixed them in 2.3. Apart from those fixes, the two differ only in the lines
; under BOARD_VL in the included file.
;
; Build it with the DC4030VL-1's EPROMs (p43205) as the input, not the DC4030VL's.
; These lines check the board-specific bytes before they are replaced:
;@expect 0040 41 02 03 00 01
;@expect 13A3 B0 01 E6 70 E5 50 24 70 3C 30 75 04 B0 02 EB 0A 3C 60 75 04 B0 01 EB 02 B0 00 26 88 45 06
;@expect 7D62 80 FE 01 75 02 B6 07 32 D2 8B C2 E7 50 E7 3A E5 50 A8 20 75 03 80 CA 80

%define BOARD_VL
%include "../DC4030VL-1/dc4030vl1_23.asm"
