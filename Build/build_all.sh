#!/bin/bash
# build_all.sh : rebuild every patched firmware and refresh the MD5s in the READMEs. Git Bash.
cd "$(dirname "$0")" || exit 1; O=../Origonal
b() { perl build_fw.pl "$1" "$2" "$3" "$4" | grep -E "expectations|ranges,|FAIL|error" | sed "s|^|$4: |"; rm -f "$(dirname "$3")/patched.raw"; }
pad() { # pad OUTPREFIX E-original O-original SIZE NAME: a full-size chip image, the new 16 KB in the top quarter or half
  for h in E O; do [ $h = E ] && s=$2 || s=$3; cat <(head -c $(($4-16384)) "$s") "$1 $h (27C128).BIN" > "$1 $h ($5).BIN"; done; }
V=$O/dc4030vl-1-43205
b $V/p43205-e.BIN $V/p43205-o.BIN DC4030VL/dc4030vl.asm "DC4030VL/DC4030VL FW 1.2 LBA"
b $V/p43205-e.BIN $V/p43205-o.BIN DC4030VL-1/dc4030vl1_23.asm "DC4030VL-1/DC4030VL-1 FW 2.3 LBA"
V=$O/eide-4030-r4-6-bios
b $V/4030_R4.6_EVEN.bin $V/4030_R4.6_ODD.bin FW46/fw46.asm "FW46/FW 4.6 LBA"
V="$O/promise-dc4030vl-2-lba-bios/Promise DC4030VL-2"
b "$V E R4.50.BIN" "$V O R4.50.BIN" DC4030VL-2/dc4030vl2_450.asm "DC4030VL-2/DC4030VL-2 FW 4.50 LBA"
pad "DC4030VL-2/DC4030VL-2 FW 4.50 LBA" "$V E R4.50.BIN" "$V O R4.50.BIN" 65536 27C512
V="$O/Promise DC200/dc200/v1.80"
b "$V/dc200_e_r180.bin" "$V/dc200_o_r180.bin" DC200/dc200_180.asm "DC200/DC200 FW 1.80 LBA"
pad "DC200/DC200 FW 1.80 LBA" "$V/dc200_e_r180.bin" "$V/dc200_o_r180.bin" 32768 27C256
V="$O/dc420roms/DC420 Firmware"
b "$V E.BIN" "$V O.BIN" DC420/dc420_13.asm "DC420/DC420 FW 1.3 LBA"
pad "DC420/DC420 FW 1.3 LBA" "$V E.BIN" "$V O.BIN" 32768 27C256
# MD5s: a README table row that starts with | `file.BIN` ends with its MD5
for r in */README.md; do perl -MDigest::MD5 -i -pe 'BEGIN{ our $d = shift } if (/^\| `([^`]+\.BIN)`.*\| ([0-9a-f]{32}) \|\s*$/ && open my $f, "<:raw", "$d/$1") { my $m = Digest::MD5->new->addfile($f)->hexdigest; s/$2/$m/ }' "$(dirname "$r")" "$r"; done
