#!/usr/bin/perl
# build_bios.pl : assemble pcbios.asm and cacheset.asm. Run from this folder.
use strict; use warnings;
my $nasm = -x '/c/Program Files/NASM/nasm.exe' ? '/c/Program Files/NASM/nasm.exe' : 'C:/Program Files/NASM/nasm.exe';
sub run { system($nasm, '-f', 'bin', @_) == 0 or die "nasm failed\n" }
sub spit { my ($f, $d) = @_; open my $h, '>:raw', $f or die "$f: $!"; print $h $d; close $h }
run('-o', 'pcbios.raw', '-l', 'pcbios.lst', 'pcbios.asm');
open my $h, '<:raw', 'pcbios.raw' or die; local $/; my $b = <$h>; close $h;
my $len = 512 * ord substr($b, 2, 1);
die "image is " . length($b) . " bytes, not $len\n" unless length $b == $len;
(my $code = $b) =~ s/\xFF+$//;
# the checksum goes in the byte at 9
substr($b, 9, 1) = "\0"; my $s = 0; $s += $_ for unpack 'C*', $b; substr($b, 9, 1) = chr(-$s & 255);
spit('pcbios.raw', $b);
my $rom = $b . "\xFF" x (16384 - $len);
spit('PCBIOS (27C128).BIN', $rom);
spit('PCBIOS (27C256).BIN', "\xFF" x 16384 . $rom);       # DC200: 32 KB chip, code in the top half
run('-o', 'CACHESET.COM', 'cacheset.asm'); unlink 'pcbios.raw';
open $h, '<', 'pcbios.lst'; my $l = <$h>; my ($res) = $l =~ /rom_init:.*?\n\s*\d+ ([0-9A-F]{8})/s;
printf "%d of %d bytes used, %d of them for INT 13h\n", length $code, $len, hex $res;
