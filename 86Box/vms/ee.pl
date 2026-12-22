# ee.pl OUT MODE HANDLER CYL HEADS SPT : the card EEPROM as V4.44's setup saves it
# (mode 1 write-back, 2 write-through, 3 off; handler 0 = PC BIOS, 1 = card BIOS)
# ee.pl cmos IN OUT CYL HEADS SPT      : AMI CMOS with drive C as type 47 (0 cylinders: none)
use strict; if ($ARGV[0] eq 'cmos') { my (undef, $i, $o, $c, $h, $s) = @ARGV; open F, '<:raw', $i or die; read F, my $b, 128;
 my $p = sub { substr($b, $_[0], length $_[1]) = $_[1] }; $p->(0x12, $c ? "\xF0" : "\0"); $p->(0x19, $c ? "\x2F" : "\0");
 $p->(0x1B, pack 'v C v C v C', $c, $h, 0xFFFF, $h > 8 ? 8 : 0, $c, $s) if $c; my $x = 0; $x += $_ for unpack 'C*', substr $b, 0x10, 0x1E; $p->(0x2E, pack 'n', $x);
 open F, '>:raw', $o; print F $b; exit }
my ($o, $m, $hd, $c, $h, $s) = @ARGV; my $b = "\0" x 128; substr($b, 0, 2) = chr($m << 4 | $hd) . "\x07"; substr($b, 2 + $_ * 16, 4) = pack 'v C C', $c, $h, $s for 0 .. 2;
my $x = 0; $x += $_ for unpack 'v*', $b; substr($b, 126, 2) = pack 'v', -$x & 0xFFFF; open F, '>:raw', $o; print F $b;
