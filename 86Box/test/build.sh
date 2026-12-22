#!/bin/bash
# Build pctest.exe with MSYS2's UCRT64 gcc. Run from Git Bash or MSYS2.
export PATH=/c/msys64/ucrt64/bin:$PATH
cd "$(dirname "$0")" || exit 1
gcc -std=gnu11 -O2 -Wall -Wextra -static -o pctest.exe pctest.c ../core/pcard.c ../core/cpu186.c && echo "built pctest.exe"
