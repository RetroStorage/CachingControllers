#!/bin/bash
# dosall.sh: dostest.sh over the firmwares, modes, INT 13h handlers and RAM sizes (V4.44 BIOS)
cd "$(dirname "$0")"; export PORT=7742
r() { bash dostest.sh "$@" | tail -1; }
for fw in ${FWS:-fw450 fw46 fw23 fw46lba fw450lba fw23lba fw12lba}; do for m in 1 2 3; do r $fw-m$m $fw.bin $m 1; done; done
[ -n "$FWS" ] || for m in 1 2 3; do r lba46-pcbios-m$m fw46lba.bin $m 0; done
[ -n "$FWS" ] || for k in 512 4096 8192; do r lba46-ram$k fw46lba.bin 1 1 $k; done
