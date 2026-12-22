# fixpe.pl FILE - lay a linked miniport out the way Microsoft's linker does: every section
# at the same place in the file as in memory, a .text name, and a valid checksum.
use strict; use warnings; local $/;
open my $f, '<:raw', $ARGV[0] or die; my $d = <$f>; close $f;
my $pe = unpack 'V', substr $d, 0x3C, 4; my $o = $pe + 24;
my ($n, $so) = (unpack('v', substr $d, $pe + 6, 2), unpack('v', substr $d, $pe + 20, 2));
my $t = $o + $so; my (@s, $end);
for my $i (0 .. $n - 1) {
    my ($vs, $va, $rs, $rp) = unpack 'V4', substr $d, $t + 40 * $i + 8, 16;
    push @s, [$va, $rs, substr($d, $rp, $rs)];
    substr($d, $t + 40 * $i, 8) = pack 'a8', '.text' if substr($d, $t + 40 * $i, 4) eq 'AUTO';
    substr($d, $t + 40 * $i + 8, 16) = pack 'V4', $vs || $rs, $va, $rs, $va;
}
substr($d, $o + 60, 4) = pack 'V', $s[0][0];                       # size of the headers
my $out = substr($d, 0, $t + 40 * $n);
for (@s) { die "overlap" if length($out) > $_->[0]; $out .= "\0" x ($_->[0] - length $out) . $_->[2] }
# wlink's relocation blocks start in the middle of a page (200h), but their offsets count from
# the start of it, so Windows would patch the wrong places. Write the blocks again, page by page.
{
    my ($rva, $size) = unpack 'V2', substr $out, $o + 96 + 5 * 8, 8;
    my ($base, $rel, $r, %p) = (unpack('V', substr $out, $o + 28, 4), substr($out, $rva, $size), '');
    while (length $rel > 8) {
        my ($va, $len) = unpack 'V2', $rel; last unless $len;
        for (unpack 'v*', substr $rel, 8, $len - 8) {
            next unless $_ >> 12;
            my $at = ($va & ~0xFFF) + ($_ & 0xFFF); my $to = unpack('V', substr $out, $at, 4) - $base;
            die sprintf "relocation at %X is no address (%X)\n", $at, $to if $_ >> 12 != 3 || $to < 0 || $to >= length $out;
            push @{$p{$va >> 12}}, $_ & 0xFFF;
        }
        substr($rel, 0, $len) = '';
    }
    for my $page (sort { $a <=> $b } keys %p) {
        my $e = pack 'v*', map { 0x3000 | $_ } sort { $a <=> $b } @{$p{$page}};
        $e .= "\0\0" if length($e) & 2;
        $r .= pack('V2', $page << 12, 8 + length $e) . $e;
    }
    my $room = length($out) - $rva; die "relocations do not fit\n" if length $r > $room;
    substr($out, $rva) = $r . "\0" x ($room - length $r);
    substr($out, $o + 96 + 5 * 8 + 4, 4) = pack 'V', length $r;
}
substr($out, $o + 56, 4) = pack 'V', length $out;                  # image size
substr($out, $o + 64, 4) = pack 'V', 0;
my $sum = 0; $sum += $_, $sum = ($sum & 0xFFFF) + ($sum >> 16) for unpack 'v*', $out . (length($out) & 1 ? "\0" : '');
substr($out, $o + 64, 4) = pack 'V', $sum + length $out;
open $f, '>:raw', $ARGV[0] or die; print $f $out;
