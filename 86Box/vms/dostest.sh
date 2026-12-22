#!/bin/bash
# dostest.sh NAME FW MODE [HANDLER] [RAM_KB] [BIOS] - DOS 6.22 copies files through the card
# in 86Box, then the disk image is checked outside the emulator.
#   FW: fw450.bin, fw46.bin, fw46lba.bin   MODE: 1 write-back, 2 write-through, 3 off
#   HANDLER: 1 the card BIOS's INT 13h (default), 0 the PC BIOS's
# Run from Git Bash. The VM is vms/t-NAME, made anew each time.
cd "$(dirname "$0")" || exit 1
name=$1 fw=$2 mode=$3 hand=${4:-1} ram=${5:-2048} bios=${6:-bios444.bin} vm=t-$1
C=812 H=16 S=63
powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Vm $vm -Stop >/dev/null 2>&1; sleep 1
rm -rf "$vm"; mkdir -p "$vm/nvr"
perl fat.pl mk $vm/hd.img $C $H $S >/dev/null
for f in base/src/*.BIN; do perl fat.pl put $vm/hd.img $f SRC/$(basename $f); done
cp base/dos622.img $vm/dos.img
perl ee.pl $vm/nvr/promise_cache.nvr $mode $hand $C $H $S
perl ee.pl cmos base/ami495.nvr $vm/nvr/ami495.nvr $C $H $S
sed -e "s/^fw_even.*/fw_even = ..\/$fw/; s/^bios_fn.*/bios_fn = ..\/$bios/; s/^ram = .*/ram = $ram/; s/dos.hdd.img/hd.img/" dos/86box.cfg > $vm/86box.cfg
powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Port ${PORT:-7741} -Vm $vm -KeepNvr -Start release 'step 6300' '!key 39' 'wait text 400000 TEST DONE' '!text' 'step 4000' quit > $vm/run.txt 2>&1
sleep 1; powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Port ${PORT:-7741} -Vm $vm -Stop >/dev/null
{ grep -v '|\s*$' $vm/run.txt | tail -28
echo "== image check"; perl fat.pl check $vm/hd.img; bad=0; n=0
want() { n=$((n+1)); [ "$1" = "$2" ] || { echo "DIFFERS: $3"; bad=$((bad+1)); }; }
for i in 0 1 2 3 4 5 6 7 8 9; do m=$(md5sum < base/src/F$i.BIN | cut -c1-32)
  for d in SRC D2 D3; do want "$m" "$(perl fat.pl md5 $vm/hd.img $d/F$i.BIN | cut -c1-32)" $d/F$i.BIN; done; done
want "$(cat base/src/F[01234].BIN | md5sum | cut -c1-32)" "$(perl fat.pl md5 $vm/hd.img BIG.BIN | cut -c1-32)" BIG.BIN
want "$(perl fat.pl md5 $vm/dos.img QBASIC.EXE)" "$(perl fat.pl md5 $vm/hd.img D4/QBASIC.EXE)" D4/QBASIC.EXE
echo "host commands: $(grep -o 'host cmd ..' $vm/promise_cache.log | sort | uniq -c | tr '\n' ';')"
[ $bad = 0 ] && grep -q '"matched":true' $vm/run.txt && echo "RESULT $name: PASS ($n files the same)" || echo "RESULT $name: FAIL ($bad of $n files differ)"; } | tee $vm/result.txt
