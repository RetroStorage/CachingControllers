# The PC side: called by build_tk.pl. Returns the image with the new INT 13h, the
# geometry hooks and a correct checksum.
use strict; use warnings;
sub patch_bios { my ($t, $c, $img, $w, $here, $nasm) = @_;
    my $v = sub { unpack 'v', $_[0] }; my $orig = substr($img, 0, 0xA000);
    my $find = sub { my ($what, $re, $n) = @_; my @a; $re =~ s{^\(\?\^}{(?^s};
        while ($orig =~ /$re/sg) { push @a, [ $-[0], $+[0] - $-[0], map { substr($orig, $-[$_], $+[$_] - $-[$_]) } 1 .. $#+ ]; pos($orig) = $-[0] + 1 }
        die sprintf("%s BIOS: %s found %d times, not %d (%s)\n", $t, $what, scalar @a, $n, join ' ', map { sprintf '%04x', $$_[0] } @a) if @a != $n; @a };
    my $target = sub { my ($at, $b) = @_; ($at + 3 + $v->($b)) & 0xFFFF };   # of a call at $at
    my %e;
    my ($hd) = $find->('INT 13h data', qr/\x30\x00\xf0\x01\x80\x00\x00\x00/, 1); $e{B_HDR} = $$hd[0];
    my ($in) = $find->('installer', qr/\x2e\xa1(..)\x2e\x8e\x1e\x06\x00\x8c\x1e\x38\x38/, 1); $e{B_PORT} = $v->($$in[2]); $e{B_REC} = $e{B_PORT} + 0x21A;
    my ($mo) = $find->('INT 13h mode', qr/\x2e\x80\x3e(..)\x02\x74/, 1); $e{B_MODE} = $v->($$mo[2]);
    my ($nu) = $find->('drive numbers', qr/\x26\xa1\x4e\x00\xa3\x36\x38\x2e\xa3..\xe8(..)/, 1); $e{F_NUM} = $target->($$nu[0] + $$nu[1] - 3, $$nu[2]);
    my ($ie) = $find->('end of installer', qr/\x6a\x00\x07\xc3(?=\x00{16})/, 1);
    my $lim = $$ie[0] + 4; $lim++ while substr($orig, $lim, 1) eq "\0"; $lim &= ~15; die "$t: room\n" if $lim - $e{B_HDR} > 0x800;
    my ($us) = $find->('setup utility', qr/\x60\x1e\x06\xfa\x2e\x8c\x16..\x2e\x89\x26/, 1); my $u = $$us[0]; $e{B_DELTA} = $u >> 4;
    my @ch = $find->('C/H/S search', qr/\x33\xc0\x33\xd2\xc3\x0b\xc0\x75\x04\x0b\xd2\x74\xf3\x51\x83\xfa\x0f.{40,90}?\x8b\xd7\x8b\xc6\x5f\x5e\x5d\x59\xc3/, 2);
    die "$t: search\n" unless $ch[0][0] < $u && $ch[1][0] > $u; $e{F_CHS} = $ch[0][0] + 5; $e{U_ORG} = $ch[1][0] + 5 - $u;
    my @call = grep { $target->($$_[0], $$_[2]) == $$in[0] } do { my @a; while ($orig =~ /\xe8(..)/sg) { push @a, [ $-[0], 3, $1 ]; pos($orig) = $-[0] + 1 } @a };
    die "$t: installer called from " . @call . " places\n" if @call != 1;

    $e{B_ENTRY} = (6 + $v->(substr($orig, 4, 2))) & 0xFFFF; die "$t: entry\n" if substr($orig, 3, 1) ne "\xe9";
    my $gap = 0xA000; $gap-- while substr($orig, $gap - 1, 1) eq "\0"; $e{B_GAP} = $gap += 2;

    my $inc = sub { spit("$w/bios.inc", "; found by bios.pl in $c->{name}\n" . join('', map { sprintf "%-9s equ 0%04Xh\n", $_, $e{$_} } sort keys %e)) };
    my $asm = sub { my ($src, $out) = @_; system($nasm, '-f', 'bin', '-w-number-overflow', "-I$w/", '-o', "$w/$out.bin", '-l', "$w/$out.lst", "$here/$src") == 0 or die "nasm $src\n"; slurp("$w/$out.bin") };
    $inc->(); my $new = $asm->('bios_lba.asm', 'bios_new');
    my %r; @r{qw(blk_end ilen install h_geo h_big h_sum h_shift u_geo u_chs u_sum u_shift u_cap res_end int13)} = unpack 'v14', substr($new, -28); substr($new, -28) = '';
    my $inst = substr($new, -$r{ilen}); $new = substr($new, 0, $r{blk_end} - $e{B_HDR});
    die sprintf("%s BIOS: %d bytes too long\n", $t, $r{blk_end} - $lim) if $r{blk_end} > $lim;
    @e{qw(U_GEO U_CHS U_SUM U_SHIFT U_CAP)} = @r{qw(u_geo u_chs u_sum u_shift u_cap)}; $inc->(); my $ut = $asm->('util.asm', 'util_new');
    my %x; @x{qw(geo sum shift chs cap)} = map { $_ + $u } unpack 'v5', substr($ut, -10); substr($ut, -10) = ''; die "$t: utility block\n" if length($ut) > $ch[1][1] - 5;

    substr($img, $e{B_HDR}, $lim - $e{B_HDR}) = $new . "\0" x ($lim - $e{B_HDR} - length $new);
    substr($img, $ch[1][0] + 5, $ch[1][1] - 5) = $ut . "\x90" x ($ch[1][1] - 5 - length $ut);
    die "$t: installer\n" if $gap + length($inst) > 0x9FFF; substr($img, $gap, length $inst) = $inst;
    substr($img, 4, 2) = w16($gap - 6);
    my $n = 4; my $put = sub { my ($at, $len, $to) = @_; substr($img, $at, $len) = "\xe8" . w16($to - $at - 3) . "\x90" x ($len - 3); $n++ };
    $put->($call[0][0], 3, $r{install});
    for ($find->('geometry', qr/\x8b\x45\x02\x89\x04\x8a\x45\x06\x88\x44\x02\x8a\x45\x0c\x88\x44\x03/, 2)) { $put->($$_[0], $$_[1], $$_[0] < $u ? $r{h_geo} : $x{geo}) }
    for ($find->('drive checksum', qr/\x8d\x5d\x2e\xe8../, 2)) { $put->($$_[0], $$_[1], $$_[0] < $u ? $r{h_sum} : $x{sum}) }
    for (grep { $$_[0] < $u } $find->('big drives', qr/\xbb\xf0\x03\xf7\xf3\xba\x10\x3f/, 2)) { $put->($$_[0], $$_[1], $r{h_big}) }
    # the utility: capacities over 32 GB and five-digit cylinder numbers
    my ($cp) = $find->('capacity', qr/\x89\x46\xfc\x68(..)\x6a\x04\x50\xe8..\x83\xc4\x06/, 1); substr($img, $$cp[0], 3) = "\xbb$$cp[2]"; $put->($$cp[0] + 3, $$cp[1] - 3, $x{cap});
    for ($find->('capacity column', qr/\x6a\x44\xe8/, 1)) { substr($img, $$_[0] + 1, 1) = "\x42" }
    my ($cw) = $find->('field widths', qr/\x07\x00(?=.{6}\x06\0\x07\0\x08\0\x09\0\x0c\0\x0d\0\x0e\0\x0f\0)/, 1); substr($img, $$cw[0], 1) = "\x08";
    my ($cd) = $find->('cylinder field', qr/\x75\x05\xb8\x05\x00\xeb\x03\xb8\x03\x00\x50/, 1); substr($img, $$cd[0] + 3, 1) = "\x06";
    for ($find->('translation', qr/\x8b\x04\x3d\x00\x04(?=\x76)/, 1)) { $put->($$_[0], $$_[1], $r{h_shift}) }

    for ($find->('banner', qr/\(V2\.\d\d\) /, 2)) { substr($img, $$_[0] + 6, 2) = "L)" }   # "V2.09L"

    # whole-image checksum: the byte the original keeps free just before the firmware
    substr($img, 0x9FFF, 1) = "\0"; substr($img, 0x9FFF, 1) = chr((-sum8(substr($img, 0, 0xA000))) & 255);
    printf "   BIOS: %d places patched, %d bytes resident, %d and %d bytes left\n", $n, $r{res_end} - $e{B_HDR}, $lim - $r{blk_end}, 0x9FFF - $gap - length $inst;
    return $img;
}
1;
