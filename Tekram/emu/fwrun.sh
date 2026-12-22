#!/bin/bash
# fwrun.sh IMAGE CHIP < list: each line is a tktest command line; ten at a time.
cd "$(dirname "$0")"; img=$1; k=$2; O=$(mktemp -d); n=0
while read -r a; do [ -z "$a" ] && continue; n=$((n+1)); f=$O/$(printf %03d $n)
 ( timeout ${LIM:-50} ./tktest.exe -k $k $a "$img" > $f 2>&1; e=$?; printf '%-52s %s %s\n' "$a" "$(grep Result $f || echo "no result (exit $e)")" "$(grep -m1 FAIL $f | cut -c1-90)" > $f.r ) &
 while [ $(jobs -r | wc -l) -ge 10 ]; do sleep 0.1; done; done; wait
grep -h passed $O/*.r | wc -l | sed 's/$/ passed/'; grep -hv passed $O/*.r; true
