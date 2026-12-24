#!/bin/bash
# Build the test programs with MSYS2's UCRT64 gcc. The CPU is the one of the Tekram emulator.
export PATH=/c/msys64/ucrt64/bin:$PATH
cd "$(dirname "$0")" || exit 1
T=../../Tekram/emu
for p in attest atpc; do [ -f $p.c ] || continue
 gcc -std=gnu11 -O2 -Wall -Wextra -static -I$T -o $p.exe $p.c acard.c $T/cpu186.c && echo "built $p.exe"; done
