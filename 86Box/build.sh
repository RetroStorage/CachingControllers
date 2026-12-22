#!/bin/bash
# Configure (first time) and build 86Box with the Promise caching card.
#   C:\msys64\usr\bin\bash.exe -l "<this folder>/build.sh"
# Uses MSYS2's UCRT64 toolchain (C:\msys64).
export MSYSTEM=UCRT64
export PATH=/ucrt64/bin:/usr/bin:$PATH
TOP="$(cd "$(dirname "$0")" && pwd)"
cd "$TOP/tree" || exit 1
if [ ! -f build/build.ninja ]; then
    cmake -S . -B build --preset regular -D QT=ON -D USE_QT6=ON -D AUTOMATION=ON \
        > "$TOP/build-config.log" 2>&1 || { tail -30 "$TOP/build-config.log"; exit 1; }
fi
"$TOP/install.sh"
cmake --build build > "$TOP/build.log" 2>&1
r=$?
tail -15 "$TOP/build.log"
exit $r
