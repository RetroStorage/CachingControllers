#!/bin/bash
# Builds drvtest.exe with MSYS2's gcc.
export PATH=/c/msys64/ucrt64/bin:$PATH; cd "$(dirname "$0")" || exit 1
gcc -std=gnu11 -O2 -Wall -Wextra -static -I. -o drvtest.exe drvtest.c ../../../86Box/core/pcard.c ../../../86Box/core/cpu186.c && echo built
