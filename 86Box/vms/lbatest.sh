#!/bin/bash
# lbatest.sh NAME FW MODE GB NEARLBA [BIOS] [RAM_KB] - DOS 7.1 (Win98 boot floppy) with an
# LBA INT 13h (XTIDE Universal BIOS in the card's option ROM place) on a FAT32 disk of
# about GB (2^30). DOS puts its new files from NEARLBA on. Checked outside the emulator.
cd "$(dirname "$0")" || exit 1
name=$1 fw=$2 mode=$3 gb=$4 near=$5 bios=${6:-xub386.bin} ram=${7:-2048} vm=l-$1
n=$((gb*2097152/257040)); C16=$((n*255)); C255=$((n*16))
powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Vm $vm -Stop >/dev/null 2>&1; sleep 1
rm -rf "$vm"; mkdir -p "$vm/nvr"
perl fat.pl mk $vm/hd.img $C255 255 63 >/dev/null
for f in base/src/*.BIN; do perl fat.pl put $vm/hd.img $f SRC/$(basename $f); done
perl fat.pl next $vm/hd.img $near
cp base/w98.img $vm/dos.img
perl fat.pl put $vm/dos.img base/CMODE$mode.COM CMODE.COM  # XTIDE does not send the mode: the card would stay in 1
perl ee.pl $vm/nvr/promise_cache.nvr $mode 0 16383 16 63
perl ee.pl cmos base/ami495.nvr $vm/nvr/ami495.nvr 0 0 0
sed -e "s/^fw_even.*/fw_even = ..\/$fw/; s/^bios_fn.*/bios_fn = ..\/$bios/; s/^ram = .*/ram = $ram/; s/dos.hdd.img/hd.img/; s/^hdd_01_parameters.*/hdd_01_parameters = 63, 16, $C16, 0, ide/" dos/86box.cfg > $vm/86box.cfg
powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Port ${PORT:-7741} -Vm $vm -KeepNvr -Start release 'step 7000' '!key 1e' 'step 4000' '!text' 'wait text 300000 TEST DONE' '!text' 'step 4000' quit > $vm/run.txt 2>&1
sleep 1; powershell.exe -NoProfile -ExecutionPolicy Bypass -File x86.ps1 -Vm $vm -Stop >/dev/null
{ grep -v '|\s*$' $vm/run.txt | tail -${LINES_OUT:-26}
echo "== image check"; perl fat.pl check $vm/hd.img; perl fat.pl ls $vm/hd.img D3 | tail -1; bad=0; n=0
want() { n=$((n+1)); [ "$1" = "$2" ] || { echo "DIFFERS: $3"; bad=$((bad+1)); }; }
for i in 0 1 2 3 4 5 6 7 8 9; do m=$(md5sum < base/src/F$i.BIN | cut -c1-32)
  for d in SRC D2 D3; do want "$m" "$(perl fat.pl md5 $vm/hd.img $d/F$i.BIN 2>&1 | cut -c1-32)" $d/F$i.BIN; done; done
want "$(cat base/src/F[01234].BIN | md5sum | cut -c1-32)" "$(perl fat.pl md5 $vm/hd.img BIG.BIN 2>&1 | cut -c1-32)" BIG.BIN
want "$(grep -a "dh 13" $vm/promise_cache.log | grep -o "cnt 0$mode")" "cnt 0$mode" "the cache mode command"
want "$(perl fat.pl md5 $vm/dos.img COMMAND.COM)" "$(perl fat.pl md5 $vm/hd.img D4/COMMAND.COM 2>&1)" D4/COMMAND.COM
echo "host commands: $(grep -o 'host cmd ..' $vm/promise_cache.log | sort | uniq -c | tr -s ' \n' ' ')"
[ $bad = 0 ] && grep -q '"matched":true' $vm/run.txt && echo "RESULT $name: PASS ($n files the same)" || echo "RESULT $name: FAIL ($bad of $n files differ)"; } | tee $vm/result.txt
