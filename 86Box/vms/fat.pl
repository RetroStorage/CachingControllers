#!/usr/bin/perl
# fat.pl - make and read FAT disk images for the card tests, outside the emulator.
#
#   fat.pl mk   IMG CYL HEADS SPT [START]   new disk: MBR and one FAT partition that
#                                           runs to the end. FAT16 up to 2 GB (type 06),
#                                           FAT32 LBA (type 0C) above. The file is sparse.
#   fat.pl put  IMG FILE [DOSPATH]          copy a file in (8.3 names; makes folders)
#   fat.pl get  IMG DOSPATH FILE            copy a file out
#   fat.pl ls   IMG [DOSPATH]               list a folder: name, size, first cluster, LBA
#   fat.pl md5  IMG DOSPATH...              MD5 of files, or of everything in a folder
#   fat.pl next IMG LBA                     FAT32: point the "next free" hint at the
#                                           cluster holding this LBA, so that DOS puts new
#                                           files there
#   fat.pl check IMG                        lost, crossed and overlong chains; FAT copies
#
# IMG may be a floppy image (no MBR) too. Any FAT12/16/32 volume in partition 1.
use strict; use warnings; use Digest::MD5;

my ($cmd, $img, @a) = @ARGV;
die "usage: see the top of fat.pl\n" unless $img;
my $F;

sub rd { my ($lba, $n) = @_; seek $F, $lba * 512, 0; my $b = ''; read $F, $b, $n * 512;
         $b .= "\0" x ($n * 512 - length $b); $b }
sub wr { my ($lba, $b) = @_; seek $F, $lba * 512, 0; print $F $b or die "write: $!" }

if ($cmd eq 'mk') { mk(@a); exit }
open $F, $cmd =~ /^(put|next)$/ ? '+<:raw' : '<:raw', $img or die "$img: $!";

# ---- volume -----------------------------------------------------------------
my $m = rd(0, 1); my $base = 0;
my $isbpb = ord($m) =~ /^(235|233)$/ && unpack('v', substr $m, 11, 2) == 512 && ord(substr $m, 0x15, 1) == 0xF0;
$base = unpack 'V', substr($m, 0x1BE + 8, 4) unless $isbpb;
my $b = rd($base, 1);
my ($spc, $res, $nf, $nroot, $t16, undef, $sf) = unpack 'x13 C v C v v C v', $b;
my $tot = $t16 || unpack 'V', substr($b, 32, 4);
$sf ||= unpack 'V', substr($b, 36, 4);
my $rootlba = $base + $res + $nf * $sf;
my $data = $rootlba + int(($nroot * 32 + 511) / 512);
my $ncl = int(($tot - ($data - $base)) / $spc);
my $bits = $ncl < 4085 ? 12 : $ncl < 65525 ? 16 : 32;
my $root = $bits == 32 ? unpack('V', substr $b, 44, 4) : 0;
my $eoc = $bits == 12 ? 0xFF8 : $bits == 16 ? 0xFFF8 : 0x0FFFFFF8;
my %sec; my %dirty;                                  # FAT sectors of copy 1

sub fsec { my $s = shift; $sec{$s} //= rd($base + $res + $s, 1) }
sub fget { my $c = shift;
    if ($bits == 12) { my $o = $c + ($c >> 1); my $v = 0;
        $v |= ord(substr fsec($_ >> 9), $_ & 511, 1) << (8 * ($_ - $o)) for $o, $o + 1;
        return $c & 1 ? $v >> 4 : $v & 0xFFF }
    my $w = $bits / 8; my $o = $c * $w; my $x = substr fsec($o >> 9), $o & 511, $w;
    $w == 2 ? unpack 'v', $x : unpack('V', $x) & 0x0FFFFFFF }
sub fset { my ($c, $v) = @_;
    if ($bits == 12) { my $o = $c + ($c >> 1); my $old = 0;
        $old |= ord(substr fsec($_ >> 9), $_ & 511, 1) << (8 * ($_ - $o)) for $o, $o + 1;
        $v = $c & 1 ? ($old & 0xF) | ($v << 4) : ($old & 0xF000) | ($v & 0xFFF);
        for ($o, $o + 1) { fsec($_ >> 9); substr($sec{$_ >> 9}, $_ & 511, 1) = chr(($v >> (8 * ($_ - $o))) & 255); $dirty{$_ >> 9} = 1 }
        return }
    my $w = $bits / 8; my $o = $c * $w; fsec($o >> 9);
    substr($sec{$o >> 9}, $o & 511, $w) = pack $w == 2 ? 'v' : 'V', $v & ($w == 2 ? 0xFFFF : 0x0FFFFFFF); $dirty{$o >> 9} = 1 }
sub fflush { for my $s (keys %dirty) { wr($base + $res + $s + $_ * $sf, $sec{$s}) for 0 .. $nf - 1 } %dirty = () }
sub lba { $data + ($_[0] - 2) * $spc }
sub chain { my $c = shift; my @c; while ($c >= 2 && $c < $eoc) { push @c, $c; die "loop in chain\n" if @c > $ncl; $c = fget($c) } @c }
my $nextc = 2;
sub alloc { my $n = shift; my @c;
    while (@c < $n) { die "disk full\n" if $nextc >= $ncl + 2; push @c, $nextc if !fget($nextc); $nextc++ }
    fset($c[$_], $_ == $#c ? $eoc | 7 : $c[$_ + 1]) for 0 .. $#c; @c }

# ---- folders: a list of sectors ----------------------------------------------
sub dsecs { my $c = shift; return map { $rootlba + $_ } 0 .. $data - $rootlba - 1 if !$c && $bits != 32;
    map { my $l = lba($_); map { $l + $_ } 0 .. $spc - 1 } chain($c || $root) }
sub entries { my $c = shift; my @e;
    for my $s (dsecs($c)) { my $x = rd($s, 1);
        for my $i (0 .. 15) { my $e = substr $x, $i * 32, 32; my $f = ord $e;
            return @e if !$f; next if $f == 0xE5; my $at = ord substr $e, 11, 1; next if $at == 15 || $at & 8;
            my ($n, $x3) = unpack 'A8 A3', $e;
            push @e, { name => $x3 ne '' ? "$n.$x3" : $n, dir => $at & 16, size => unpack('V', substr $e, 28, 4),
                       cl => unpack('v', substr $e, 26, 2) | ($bits == 32 ? unpack('v', substr $e, 20, 2) << 16 : 0), at => [$s, $i] } } }
    @e }
sub n83 { my ($n, $x) = split /\./, uc shift; pack 'A8 A3', $n, $x // '' }
sub add { my ($dir, $name, $attr, $cl, $size) = @_;
    my $e = n83($name) . chr($attr) . "\0" x 8 . pack('v v v v V', $cl >> 16, 0x6000, 0x5C94, $cl & 0xFFFF, $size);
    for my $s (dsecs($dir)) { my $x = rd($s, 1);
        for my $i (0 .. 15) { next if ord(substr $x, $i * 32, 1) =~ /^[^0]/ && ord(substr $x, $i * 32, 1) != 0xE5;
            substr($x, $i * 32, 32) = substr($e, 0, 20) . pack('v', $cl >> 16) . substr($e, 22, 0) . pack('v v v V', 0x6000, 0x5C94, $cl & 0xFFFF, $size);
            wr($s, $x); return } }
    die "folder full\n" }
sub find { my @p = grep { $_ ne '' } split m{[\\/]}, uc(shift // ''); my $c = 0; my $e = { dir => 1, cl => 0, size => 0, name => '\\' };
    for my $p (@p) { ($e) = grep { $_->{name} eq $p } entries($c); return undef unless $e; $c = $e->{cl} } $e }
sub content { my $e = shift; my $o = ''; $o .= rd(lba($_), $spc) for chain($e->{cl}); substr $o, 0, $e->{size} }

if ($cmd eq 'ls') { my $d = find($a[0]) or die "not found\n";
    printf "FAT%d, partition at %d, data at %d, %d clusters of %d sectors\n", $bits, $base, $data, $ncl, $spc;
    printf "%-13s %10s  cluster %-8d LBA %d\n", $_->{name}, $_->{dir} ? '<DIR>' : $_->{size}, $_->{cl}, $_->{cl} ? lba($_->{cl}) : 0 for entries($d->{cl}) }
elsif ($cmd eq 'get') { my $e = find($a[0]) or die "not found\n"; open my $o, '>:raw', $a[1] or die; print $o content($e) }
elsif ($cmd eq 'md5') { for my $p (@a) { my $e = find($p) or do { print "missing                           $p\n"; next };
        for my $f ($e->{dir} ? grep { !$_->{dir} } entries($e->{cl}) : $e) { print Digest::MD5::md5_hex(content($f)), "  $f->{name}\n" } } }
elsif ($cmd eq 'put') { open my $i, '<:raw', $a[0] or die "$a[0]: $!"; local $/; my $x = <$i>;
    my @p = grep { $_ ne '' } split m{[\\/]}, uc($a[1] // ''); my $name = @p ? pop @p : uc $a[0] =~ s{.*[\\/]}{}r; my $d = 0;
    for my $p (@p) { my ($e) = grep { $_->{name} eq $p } entries($d);
        if (!$e) { my ($c) = alloc(1); my $z = "\0" x ($spc * 512);
            substr($z, 0, 64) = join '', map { pack('A11 C x8 v v v v V', $_->[0], 16, $_->[1] >> 16, 0x6000, 0x5C94, $_->[1] & 0xFFFF, 0) } ['.', $c], ['..', $d];
            wr(lba($c), $z); fflush(); add($d, $p, 16, $c, 0); $d = $c } else { $d = $e->{cl} } }
    if (my ($old) = grep { $_->{name} eq $name } entries($d)) { fset($_, 0) for chain($old->{cl});
        my $s = rd($old->{at}[0], 1); substr($s, $old->{at}[1] * 32, 1) = "\xE5"; wr($old->{at}[0], $s) }
    my $cs = $spc * 512; my @c = length $x ? alloc(int((length($x) + $cs - 1) / $cs)) : ();
    wr(lba($c[$_]), substr($x, $_ * $cs, $cs)) for 0 .. $#c;
    fflush(); add($d, $name, 32, $c[0] // 0, length $x) }
elsif ($cmd eq 'next') { die "FAT32 only\n" if $bits != 32; my $c = int(($a[0] - $data) / $spc) + 2; my $s = rd($base + 1, 1);
    substr($s, 492, 4) = pack 'V', $c; wr($base + 1, $s); print "next free: cluster $c, LBA ", lba($c), "\n" }
elsif ($cmd eq 'check') { my ($bad, %own) = (0);
    my $walk; $walk = sub { my ($d, $path) = @_;
        for my $e (entries($d)) { next if $e->{name} =~ /^\./; my @c = chain($e->{cl});
            for (@c) { if ($own{$_}) { print "crossed: $path\\$e->{name} and $own{$_}\n"; $bad++ } $own{$_} = "$path\\$e->{name}" }
            if (!$e->{dir} && @c != int(($e->{size} + $spc * 512 - 1) / ($spc * 512))) { print "length: $path\\$e->{name}\n"; $bad++ }
            $walk->($e->{cl}, "$path\\$e->{name}") if $e->{dir} } };
    if ($bits == 32) { $own{$_} = 'root' for chain($root) }
    $walk->(0, ''); my $lost = 0;
    my $used = $bits == 32 ? undef : $ncl + 1;
    if ($used) { for (2 .. $used) { $lost++ if fget($_) && !$own{$_} } }
    my $diff = 0; for my $s (0 .. $sf - 1) { last if $s > 4096; $diff++ if rd($base + $res + $s, 1) ne rd($base + $res + $s + $sf, 1) }
    print "lost clusters: ", ($used ? $lost : 'not counted (FAT32)'), ", FAT copies differ in $diff sectors, bad $bad\n"; exit($bad || $lost || $diff ? 1 : 0) }
else { die "unknown command\n" }

sub mk { my ($cyl, $h, $spt, $start) = @_; $start ||= $spt; my $n = $cyl * $h * $spt; my $big = $n > 4194304;
    unlink $img; open $F, '+>:raw', $img or die "$img: $!"; close $F;
    system('fsutil', 'sparse', 'setflag', $img) if $^O =~ /msys|cygwin|MSWin/;
    open $F, '+<:raw', $img or die; my $ps = $n - $start;
    my $chs = sub { my $l = shift; my $c = int($l / ($h * $spt)); return "\xFE\xFF\xFF" if $c > 1023;
        my $hd = int($l / $spt) % $h; my $s = $l % $spt + 1; pack 'C3', $hd, $s | (($c >> 2) & 0xC0), $c & 255 };
    my $mbr = "\0" x 512; substr($mbr, 0x1BE, 16) = "\x80" . $chs->($start) . ($big ? "\x0C" : "\x06") . $chs->($n - 1) . pack 'V V', $start, $ps;
    substr($mbr, 510, 2) = "\x55\xAA"; wr(0, $mbr);
    my ($spc, $sf, $res, $rs) = $big ? ($n > 32 * 2097152 ? 64 : $n > 16 * 2097152 ? 32 : 16, 0, 32, 0) : (0, 0, 1, 32);
    if (!$big) { $spc = 2; $spc *= 2 while $ps / $spc > 65000 }
    my $cl = int(($ps - $res - $rs) / $spc); $sf = int(($cl + 2) * ($big ? 4 : 2) / 512) + 1;
    my $bs = "\xEB\x58\x90MSWIN4.1" . pack 'v C v C v v C v v v V V', 512, $spc, $res, 2, $big ? 0 : 512, 0, 0xF8, $big ? 0 : $sf, $spt, $h, $start, $ps;
    $bs .= $big ? pack('V v v V v v x12 C C C V a11 a8', $sf, 0, 0, 2, 1, 6, 0x80, 0, 0x29, 0x20261220, 'PROMISE    ', 'FAT32   ')
                : pack('C C C V a11 a8', 0x80, 0, 0x29, 0x20261220, 'PROMISE    ', 'FAT16   ');
    $bs .= "\0" x (510 - length $bs) . "\x55\xAA"; wr($start, $bs);
    if ($big) { wr($start + 6, $bs); my $fs = 'RRaA' . "\0" x 480 . 'rrAa' . pack('V V', $cl - 1 - int(2 * $sf / $spc), 3) . "\0" x 12 . "\0\0\x55\xAA";
        wr($start + 1, $fs); wr($start + 7, $fs) }
    my $f = $big ? pack('V3', 0x0FFFFFF8, 0x0FFFFFFF, 0x0FFFFFFF) : pack('v2', 0xFFF8, 0xFFFF);
    wr($start + $res + $_ * $sf, $f . "\0" x (512 - length $f)) for 0, 1;
    wr($n - 1, "\0" x 512); print "$n sectors, ", $big ? 'FAT32' : 'FAT16', ", $spc sectors a cluster\n" }
