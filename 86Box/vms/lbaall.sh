#!/bin/bash
# lbaall.sh: lbatest.sh over the interesting places, patched firmware and the originals
cd "$(dirname "$0")"; export PORT=7741
r() { bash lbatest.sh "$@" | tail -1; }
for m in 1 2 3; do
  r lba46-20g-m$m fw46lba.bin $m 20 17500000      # above 8.4 GB
  r lba46-127g-m$m fw46lba.bin $m 127 266000000   # near the end of LBA28
done
r lba46-8g-m1 fw46lba.bin 1 20 16760000           # files across the 8 GiB line (LBA 16777216)
r lba46-4g-m3 fw46lba.bin 3 4 1000000             # cache off, above 256 MB
for fw in fw450lba fw23lba fw12lba; do for m in 1 2 3; do r $fw-20g-m$m $fw.bin $m 20 17500000; done; done
r lba450-4g-m3 fw450lba.bin 3 4 1000000
[ -n "$SKIP_ORIG" ] && exit
r orig46-4g-m1 fw46.bin 1 4 1000000               # controls: the originals
r orig46-4g-m3 fw46.bin 3 4 1000000
r orig46-20g-m1 fw46.bin 1 20 17500000
r orig450-20g-m1 fw450.bin 1 20 17500000
r orig450-4g-m3 fw450.bin 3 4 1000000
