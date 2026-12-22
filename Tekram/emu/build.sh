#!/bin/bash
# Build tktest.exe with MSYS2's UCRT64 gcc.
export PATH=/c/msys64/ucrt64/bin:$PATH
cd "$(dirname "$0")" || exit 1
gcc -std=gnu11 -O2 -Wall -Wextra -static -o tktest.exe tktest.c tcard.c cpu186.c && echo "built tktest.exe"
gcc -std=gnu11 -O2 -Wall -Wextra -static -o tkpc.exe tkpc.c tcard.c cpu186.c && echo "built tkpc.exe"
