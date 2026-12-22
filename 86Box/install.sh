#!/bin/bash
# Copy the card into the 86Box tree (tree/) and hook it up. Safe to run again.
TOP="$(cd "$(dirname "$0")" && pwd)"
D="$TOP/tree/src/disk"
put() { [ "$(cat "$1")" = "$(cat "$2" 2>/dev/null)" ] || cp "$1" "$2"; }
put "$TOP/device/hdc_promise_cache.c" "$D/hdc_promise_cache.c"
sed 's/"cpu186.h"/"promise_cpu186.h"/; s/"pcard.h"/"promise_pcard.h"/' "$TOP/core/pcard.c"  > /tmp/a && put /tmp/a "$D/promise_pcard.c"
sed 's/"cpu186.h"/"promise_cpu186.h"/'                                  "$TOP/core/pcard.h"  > /tmp/a && put /tmp/a "$D/promise_pcard.h"
sed 's/"cpu186.h"/"promise_cpu186.h"/'                                  "$TOP/core/cpu186.c" > /tmp/a && put /tmp/a "$D/promise_cpu186.c"
put "$TOP/core/cpu186.h" "$D/promise_cpu186.h"
rm -f /tmp/a
grep -q promise_pcard "$D/CMakeLists.txt" ||
    sed -i 's/^    hdc_ide_qd6500.c$/&\n    hdc_promise_cache.c\n    promise_cpu186.c\n    promise_pcard.c/' "$D/CMakeLists.txt"
grep -q promise_cache "$D/hdc.c" ||
    sed -i 's/^    { &ide_qd6500_vlb_device  .*$/&\n    { \&promise_cache_vlb_device            },/' "$D/hdc.c"
H="$TOP/tree/src/include/86box/hdc.h"
grep -q promise_cache "$H" ||
    sed -i 's/^extern const device_t ide_qd6500_vlb_device;.*$/&\nextern const device_t promise_cache_vlb_device;                 \/* Promise DC4030VL and EIDE4030Plus caching VLB *\//' "$H"
command -v git > /dev/null || exit 0
cd "$TOP/tree" || exit 1
git config core.safecrlf false
git add -N src && git diff > "$TOP/device/86box-promise-cache.patch"
git diff --stat
