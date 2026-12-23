; Promise DC4030VL-2 firmware 4.50 (board type 43h), patched for LBA up to 128 GB.
;
; 4.50 and 4.6 are the same code at the same addresses up to 7C00h, except for the version
; byte and two bytes in a start-up routine. So this uses the EIDE4030Plus patch, without its repair
; of the memory test: FW450 leaves that out. The start-up code above 7C00h is 4.50's own, and isn't changed.
;@expect 0040 43 04 05 00

%define FW450
%include "../FW46/fw46.asm"
