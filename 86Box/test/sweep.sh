#!/bin/bash
# sweep.sh OUT FW...: each firmware image over CPU speeds, cache sizes, disk sizes and seeds, all modes and protocols
cd "$(dirname "$0")"; out=$1; shift
export PATH=/c/msys64/ucrt64/bin:$PATH; mkdir -p speed
for z in 12 16 20 30 40; do gcc -std=gnu11 -O2 -static -DPCARD_HZ=${z}000000 -o speed/p$z.exe pctest.c ../core/pcard.c ../core/cpu186.c; done
one() { printf '%s MHz %s disk %s MB cache %s KB seed %s: %s\n' $1 $(basename $2 .bin) $3 $4 $5 "$(./speed/p$1.exe -s $3 -r $4 -m 123 -p clp -n 1000 -x $5 $2 2>&1 | grep -a 'FAIL: \|^Result' | head -1)"; }
export -f one
for f in "$@"; do for z in 12 16 20 30 40; do for r in 512 2048; do for d in 400 20000; do for x in 1 2 3; do
echo $z $f $d $r $x; done; done; done; done; done | xargs -P 8 -L 1 bash -c 'one $0 $1 $2 $3 $4' | sort > "$out"
for f in "$@"; do b=$(basename $f .bin); echo "$b: $(grep -c "MHz $b disk.*passed" "$out") of $(grep -c "MHz $b disk" "$out") pass"; done
grep -v passed "$out"
