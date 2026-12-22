#!/bin/bash
# linktest.sh: link drives 0 and 1 (D0 link D2) in the setup utility with keystrokes, save,
# restart, then the INT 13h test. ROMs from ../src/work.
cd "$(dirname "$0")"; D=5000; U=4800; E=1c0d; R=../src/work
K=3c00,3c00,$E,$E,$D,$D,$D,$D,4b00,$E,$D,$E,$D,$D,$E,$D,$D,$D,$E,$U,$U,$E,$D,$D,$E,011b,4400,$E,$E
bash pcrun.sh <<X
-K $K -s 131072,131072 -c 268430085 -n 300 $R/DC600CF/DC600CF.bin
-K $K -s 131072,60000,400 -c 268430085 -a -3 -k 1 $R/DC680CD/DC680CD.bin
-K $K -s 400,300 -c 818496 $R/DC600CF/DC600CF.bin
-K $K -s 400,3000 -c 818496 -a $R/DC600C/DC600C.bin
-K $K -s 3000,2500 -c 6143760 -k 1 $R/DC680CD/DC680CD.bin
-K $K -s 60000,60000 -c 122865120 -3 $R/DC600C/DC600C.bin
X
