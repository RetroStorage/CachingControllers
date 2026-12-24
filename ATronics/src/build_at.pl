#!/usr/bin/perl
# Builds the LBA firmware (and BIOS) for the ATronics VL-CACHE. perl build_at.pl
use strict; use warnings; use File::Basename; use File::Spec; use Digest::MD5 'md5_hex';
my $here = dirname(File::Spec->rel2abs($0)); my $orig = "$here/../../Origonal/data-technology-corporation-dtc2177a"; my $nasm = 'C:/Program Files/NASM/nasm.exe';
sub slurp { open my $h, '<:raw', $_[0] or die "$_[0]: $!"; local $/; my $d = <$h>; $d }
sub spit  { open my $h, '>:raw', $_[0] or die "$_[0]: $!"; print $h $_[1]; close $h }
sub sum8  { unpack('%8C*', $_[0]) }
mkdir "$here/work"; mkdir "$here/../ROM"; chdir "$here/work" or die;
my $fw = slurp("$orig/2177 firmware 4.10.BIN"); die "MD5 of the original firmware is wrong\n" if md5_hex($fw) ne '83c66e6b3d7080343e4e6f7eabcc1e6a';
spit('fw_orig.bin', $fw);
system($nasm, '-w+error=number-overflow', '-f', 'bin', '-o', 'fw_new.bin', '-l', 'fw_new.lst', "$here/fw_lba.asm") == 0 or die "nasm\n";
my $new = slurp('fw_new.bin'); die 'size ' . length($new) . "\n" if length $new != 32768;
# the byte before NEWEND is the checksum
my $end = 0x5000; $end-- while substr($new, $end - 1, 1) eq "\0"; substr($new, $end + 1, 1) = chr(-sum8($new) & 255); die "checksum\n" if sum8($new);
spit("$here/../ROM/VL-CACHE_FW_4.30_LBA.bin", $new);
my $d = 0; substr($fw, $_, 1) ne substr($new, $_, 1) and $d++ for 0 .. 0x35AF, 0x5000 .. 0x7FFF;
printf "firmware 4.30: new code %04X-%04X (%d bytes), %d bytes changed in the old code\n", 0x35B0, $end, $end - 0x35B0, $d;

my $bios = slurp("$orig/2177 bios 1.10.BIN"); die "MD5 of the original BIOS is wrong\n" if md5_hex($bios) ne '9cb20493b4f0b7163fadfe6956536f19';
spit('bios_orig.bin', $bios);
system($nasm, '-w+error=number-overflow', '-f', 'bin', '-o', 'bios_new.bin', '-l', 'bios_new.lst', "$here/bios_lba.asm") == 0 or die "nasm\n";
$new = slurp('bios_new.bin'); die 'size ' . length($new) . "\n" if length $new != 16384;
# the ROM is 14 KB for the PC: checksum in its last byte; the 2 KB behind have their own
$end = 0x36FF; $end-- while substr($new, $end - 1, 1) eq "\0";
substr($new, 0x36FF, 1) = chr(-sum8(substr($new, 0, 0x3800)) & 255); die "checksum\n" if sum8(substr($new, 0, 0x3800)) or sum8($new);
spit("$here/../ROM/VL-CACHE_BIOS_1.20_LBA.bin", $new);
$d = 0; substr($bios, $_, 1) ne substr($new, $_, 1) and $d++ for 0 .. 0x2C8F;
printf "BIOS 1.20: new code 2C90-%04X (%d bytes), %d bytes changed in the old code\n", $end, $end - 0x2C90, $d;
