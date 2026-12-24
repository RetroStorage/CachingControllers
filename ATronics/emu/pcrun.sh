#!/bin/bash
# Runs each line of stdin as an atpc test, ten at a time. First two words: BIOS and firmware, o = original, n = new; the rest are options.
# LIM = seconds per test, V = lines to show of a failed one.
cd "$(dirname "$0")"; O=$(mktemp -d); n=0; D=../../Origonal/data-technology-corporation-dtc2177a
cp "$D/2177 bios 1.10.BIN" $O/bo; cp "$D/2177 firmware 4.10.BIN" $O/fo; cp ../ROM/VL-CACHE_BIOS_1.20_LBA.bin $O/bn; cp ../ROM/VL-CACHE_FW_4.30_LBA.bin $O/fn; T=$(cygpath -m $O)
while read -r b f l; do case "$b" in ''|'#'*) continue;; esac; n=$((n+1)); r=$O/r$(printf %03d $n)
 ( timeout ${LIM:-55} ./atpc.exe $T/b$b -f $T/f$f $l > $r 2>&1; echo "exit $?" >> $r; printf '%-75s %s\n' "$b $f $l" "$(grep Result $r || tail -1 $r)" > $r.t ) &
 while [ $(jobs -r | wc -l) -ge 10 ]; do sleep 0.1; done; done; wait
cat $O/*.t | grep -v 'Result: passed'; echo "$(cat $O/*.t | grep -c 'Result: passed') of $n passed"
[ -n "$V" ] && for r in $O/r???; do grep -q 'Result: passed' $r || { echo "== $r"; tr -d '\r' < $r | grep -v 'CACHE DRAM' | head -$V; }; done; rm -rf $O; true
