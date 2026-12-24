#!/bin/bash
# fwrun.sh IMAGE [more options] < list: each line is an attest command line; ten at a time.
cd "$(dirname "$0")"; img=$1; shift; O=$(mktemp -d); n=0
while read -r a; do [ -z "$a" ] && continue; n=$((n+1)); f=$O/$(printf %03d $n)
 ( timeout ${LIM:-50} ./attest.exe "$@" $a "$img" > $f 2>&1; e=$?; printf '%-46s %s %s\n' "$a" "$(grep Result $f || echo "no result (exit $e)")" "$(grep -m1 -A1 FAIL $f | tr -s '\n ' ' ' | cut -c1-${W:-150})" > $f.r ) &
 while [ $(jobs -r | wc -l) -ge 14 ]; do sleep 0.1; done; done; wait
cat $O/*.r | grep -c 'Result: passed' | sed 's/$/ passed/'; [ -n "$ALL" ] && cat $O/*.r || grep -hv 'Result: passed' $O/*.r; rm -r "$O"
