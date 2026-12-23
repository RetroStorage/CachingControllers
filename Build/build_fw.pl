#!/usr/bin/perl
# Build a patched Promise caching-controller firmware from the original E/O EPROMs.
#
#   perl build_fw.pl <even.bin> <odd.bin> <patch.asm> <out prefix>
#
# 1. Interleave the even/odd EPROMs and take the top 32 KB (the code the card's
#    CPU runs at F800:0000). Write it as orig.bin next to the .asm.
# 2. Assemble the .asm with NASM (it incbins orig.bin and overlays the patches).
# 3. Check every ";@expect ADDR HEX" line in the .asm against orig.bin, so a patch
#    never lands on bytes we didn't look at.
# 4. Fix the 16-bit word checksum (word at offset 0) so the image sums to 0000h.
# 5. List every changed byte range, then split into two 16 KB EPROMs (27C128).
use strict; use warnings;
use File::Basename; use File::Spec;

my ($even, $odd, $asm, $out) = @ARGV;
die "usage: build_fw.pl even odd patch.asm outprefix\n" unless $out;
$_ = File::Spec->rel2abs($_) for ($even, $odd, $asm, $out);
my $nasm = 'C:/Program Files/NASM/nasm.exe';

sub slurp { my $f = shift; open my $h, '<:raw', $f or die "$f: $!"; local $/; my $d = <$h>; $d }
sub spit  { my ($f, $d) = @_; open my $h, '>:raw', $f or die "$f: $!"; print $h $d; close $h }
sub wsum  { my $d = shift; my $s = 0; $s += $_ for unpack('v*', $d); $s & 0xFFFF }

my ($e, $o) = (slurp($even), slurp($odd));
die "even/odd sizes differ\n" unless length $e == length $o;
my $img = join '', map { substr($e, $_, 1) . substr($o, $_, 1) } 0 .. length($e) - 1;
my $orig = substr($img, -32768);
die sprintf("original word sum is %04X, not 0000\n", wsum($orig)) if wsum($orig);
die "reset vector not JMP F800:xxxx\n" unless substr($orig, 0x7FF0, 1) eq "\xEA"
    && unpack('v', substr($orig, 0x7FF3, 2)) == 0xF800;

my $dir = dirname(File::Spec->rel2abs($asm));
spit("$dir/orig.bin", $orig);

# Expectations
my $src = slurp($asm);
# checks in included patch files count too
$src =~ s{^\s*%include\s+"([^"]+)"}{slurp("$dir/$1")}mge;
# not the ones in an %ifndef NAME ... %endif block when the source defines NAME
$src =~ s/^%ifndef $_\b.*?^%endif//msg for $src =~ /^%define\s+(FW\w+)/mg;
my $bad = 0; my $nexp = 0;
while ($src =~ /^\s*;\@expect\s+([0-9A-Fa-f]+)\s+([0-9A-Fa-f ]+?)\s*$/mg) {
    my ($a, $hex) = (hex $1, $2); $hex =~ s/\s+//g;
    my $want = pack('H*', $hex); my $have = substr($orig, $a, length $want);
    $nexp++;
    if ($have ne $want) {
        printf "EXPECT FAIL at %04X: want %s have %s\n", $a, unpack('H*', $want), unpack('H*', $have);
        $bad++;
    }
}
die "$bad expectation(s) failed\n" if $bad;
print "expectations: $nexp ok\n";

# Assemble
chdir $dir or die;
my $raw = "$dir/patched.raw";
my $base = basename($asm);
system($nasm, '-f', 'bin', '-o', $raw, '-l', "$dir/patched.lst", $base) == 0 or die "nasm failed\n";
my $new = slurp($raw);
die sprintf("patched image is %d bytes, not 32768\n", length $new) unless length $new == 32768;

# Identification: the byte at 43h (0 in every original) goes to the PC in the settings block
# (vendor command F0h/10h, byte 1). "L" tells the new BIOS that this firmware takes LBA28.
die "byte 43h is in use\n" if substr($orig, 0x43, 1) ne "\0";
substr($new, 0x43, 1) = "L";

# Checksum
substr($new, 0, 2) = "\0\0";
my $fix = (0x10000 - wsum($new)) & 0xFFFF;
substr($new, 0, 2) = pack('v', $fix);
die "checksum fix failed\n" if wsum($new);
printf "checksum word: %04X (was %04X)\n", $fix, unpack('v', $orig);

# Changed ranges
my @r; my $i = 0;
while ($i < 32768) {
    if (substr($new, $i, 1) ne substr($orig, $i, 1)) {
        my $s = $i; $i++ while $i < 32768 && substr($new, $i, 1) ne substr($orig, $i, 1);
        push @r, [$s, $i - 1];
    } else { $i++ }
}
my $tot = 0; $tot += $_->[1] - $_->[0] + 1 for @r;
printf "%d changed ranges, %d bytes:\n", scalar @r, $tot;
print join('', map { sprintf "  %04X-%04X\n", @$_ } @r);

# Split
my ($ne, $no) = ('', '');
for my $k (0 .. 32767) { if ($k & 1) { $no .= substr($new, $k, 1) } else { $ne .= substr($new, $k, 1) } }
spit("$out E (27C128).BIN", $ne);
spit("$out O (27C128).BIN", $no);
spit("$out (32K image).BIN", $new);
print "wrote $out E/O (27C128).BIN\n";
