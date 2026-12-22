#!/bin/bash
# Runs each line of stdin as "tkpc ARGS", eight at a time; prints name and result.
cd "$(dirname "$0")"; O=$(mktemp -d); n=0
while read -r l; do [ -z "$l" ] && continue; n=$((n+1)); f=$O/$(printf %03d $n)
 ( timeout ${LIM:-55} ./tkpc.exe $l > $f 2>&1; echo "exit $?" >> $f; printf '%-70s %s\n' "$l" "$(grep Result $f || tail -1 $f)" > $f.r ) &
 while [ $(jobs -r | wc -l) -ge 8 ]; do sleep 0.1; done; done; wait
cat $O/*.r; [ -n "$V" ] && for f in $O/???; do grep -L "Result: passed" $f | xargs -r head -${V}; done; true
