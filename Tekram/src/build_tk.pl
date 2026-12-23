#!/usr/bin/perl
# Build a patched Tekram "Green Cache" ROM.
#   perl build_tk.pl <target>|all
# Finds every patch site by pattern in the original firmware (and stops when the
# count is not what it should be), assembles fw_lba.asm and bios_lba.asm into
# free space, patches, fixes both checksums, and writes the images to ..\ROM.
use strict; use warnings; use File::Basename; use File::Spec; use Digest::MD5 'md5_hex';
my $here = dirname(File::Spec->rel2abs($0)); my $root = "$here/../.."; my $nasm = 'C:/Program Files/NASM/nasm.exe';
require "$here/targets.pl"; our %T;
my @want = @ARGV ? ($ARGV[0] eq 'all' ? sort keys %T : @ARGV) : die "usage: build_tk.pl target|all\n";
sub slurp { open my $h, '<:raw', $_[0] or die "$_[0]: $!"; local $/; my $d = <$h>; $d }
sub spit  { open my $h, '>:raw', $_[0] or die "$_[0]: $!"; print $h $_[1]; close $h }
sub sum8  { unpack('%8C*', $_[0]) }
sub w16   { pack('v', $_[0] & 0xFFFF) }

for my $t (@want) {
    my $c = $T{$t} or die "no target $t\n"; my $w = "$here/work/$t"; mkdir "$here/work"; mkdir $w;
    my $img;
    if ($c->{odd}) { my ($e, $o) = (slurp("$root/$c->{even}"), slurp("$root/$c->{odd}"));
        $img = join '', map { substr($e, $_, 1) . substr($o, $_, 1) } 0 .. length($e) - 1 }
    else { $img = slurp("$root/$c->{img}") }
    die "$t: not 64 KB\n" unless length $img == 65536;
    die "$t: MD5 of the original is wrong\n" if $c->{md5} && md5_hex($img) ne $c->{md5};
    my $fw = substr($img, 0xA000); my $orig = $fw;
    die "$t: firmware checksum\n" if sum8($fw); die "$t: BIOS checksum\n" if sum8(substr($img, 0, 0xA000));
    print "== $t: $c->{name}\n";

    my %e; my @done;
    # find($what, $regex, $count): offsets of all matches; captures go through @$cap
    my $find = sub { my ($what, $re, $n) = @_; my @a; $re =~ s{^\(\?\^}{(?^s};
        while ($orig =~ /$re/sg) { my @c = map { substr($orig, $-[$_], $+[$_] - $-[$_]) } 1 .. $#+; push @a, [ $-[0], $+[0] - $-[0], @c ]; pos($orig) = $-[0] + 1 }
        die sprintf("%s: %s found %d times, not %d (%s)\n", $t, $what, scalar @a, $n, join ' ', map { sprintf '%04x', $$_[0] } @a) if defined $n && @a != $n;
        @a };
    my $v = sub { unpack 'v', $_[0] };
    my $W = '(..)'; my $rel = sub { my ($end, $b) = @_; ($end + unpack('v', $b)) & 0xFFFF };

    # --- addresses -----------------------------------------------------------
    my ($m) = $find->('host decode', qr/\xa0(..)\x8a\xd8\x80\xeb\xa0\x81\xe3\xf0\x00/, undef); $e{R_DH} = $v->($$m[2]);
    my $dh = quotemeta w16($e{R_DH});
    my @hm = $find->('host decode', qr/\xa0$dh\x8a\xd8\x80\xeb\xa0\x81\xe3\xf0\x00(?:\x24\x0f)?\x88\x1e(..)\xd1\xeb(?:\x24\x0f)?\xf6\xa7(..)\x02\x06(..)\x80\xd4\x00\x48\x8b\xc8\xa0(..)\x8a\x26(..)\xf7\xa7(..)\x03\xc1\x83\xd2\x00/, 4);
    @e{qw(V_SEL R_SEC R_CL R_CH)} = map { $v->($_) } @{ $hm[0] }[2, 4, 5, 6]; $e{T_LOG} = $v->($hm[0][3]) - 4;
    my @isr = grep { $v->($$_[2]) != $e{V_SEL} } @hm; die "$t: ISR\n" unless @isr == 1; $e{V_SELI} = $v->($isr[0][2]);
    my @tag = $find->('tag', qr/\x8b\xf0\x8a\x0e(..)\xd3\xee\x81\xe6\xff\x0f\x8a\x0e(..)\xd3\xe8\xd3\xca\x0b\xc2/, 3); $e{V_SH} = $v->($tag[0][2]);
    my ($tb) = $find->('tables', qr/\xbe(..)\xbb(..)\xbf(..)\x8b\x04\x0b\xc0\x74/, 1); $e{EE_LOG} = $v->($$tb[2]); $e{T_CAP} = $v->($$tb[4]);
    die "$t: T_LOG\n" if $v->($$tb[3]) != $e{T_LOG}; $e{EE_PHYS} = $e{EE_LOG} - 24;
    my ($jt) = $find->('command table', qr/\x8a\x1e(..)\xd1\xe3\x2e\xff\xa7(..)/, 1); my $ct = $v->($$jt[3]); my $cmd = sub { $v->(substr($orig, $ct + 2 * $_[0], 2)) };
    $e{R_FEAT} = $v->($$jt[2]) - 12; $e{R_CNT} = $e{R_FEAT} + 2; die "$t: registers\n" if $e{R_SEC} != $e{R_FEAT} + 4;
    my ($ml) = $find->('line size', qr/\x33\xdb\x8a\x1e(..)\xc1\xe3\x02/, 1); $e{V_LINE} = $v->($$ml[2]);
    my ($lk) = $find->('line link', qr{\x8b\x3e(..)\x89\x7c\x0e\x89\x75\x0c\x89\x36\1\xc3}, 1); $e{V_PREV} = $v->($$lk[2]);
    my ($vic) = $find->('eviction', qr{\x8b\x36(..)\x3b\x36(..)\x75.\x5e\x89\x36\1}, 1); $e{V_KEEP} = $v->($$vic[3]);
    my ($rs) = $find->('retry restore', qr{(?<=\x74.)\xa0(..)\xa2(..)(?=\x8b\x1e)}, 1); $e{V_SAVE} = $v->($$rs[2]); $e{V_LINK} = $v->($$rs[3]);
    my ($sv) = $find->('retry save', qr{\xa0\Q$$rs[3]\E\xa2\Q$$rs[2]\E}, 1);
    my ($ab) = $find->('abort', qr/\xc6\x06(..)\x73\xc6\x06(..)\x04\xa2(..)\xc6\x06..\x53(\xe9|\xeb)(.)(.)/, 1);
    $e{F_ABORT} = $$ab[0]; $e{R_HS} = $v->($$ab[2]); $e{R_TRIG} = $v->($$ab[4]);
    my ($wt) = $find->('host wait', qr/\xf6\x06..\x08\x75\x0d\xf6\x06..\x08\x74\xf2\xc6\x06(..)\x3e\xf9\xc3/, 1); $e{F_WAIT} = $$wt[0]; $e{R_CTL} = $v->($$wt[2]);
    my $ends = $rel->($$ab[0] + $$ab[1], $$ab[6] . $$ab[7]);
    $e{F_MAIN} = $$ab[5] eq "\xe9" ? $ends : die "$t: main\n";
    @e{qw(O_C20 O_C30 O_C40 O_CC0 O_CC1 O_FMT)} = map { $cmd->($_) } 0x20, 0x30, 0x40, 0xC0, 0xC1, 0xA6;
    my $ec = $cmd->(0xEC);
    my @es = grep { $$_[0] > $ec && $$_[0] < $ec + 0x60 && substr($orig, $v->($$_[2]), 84) =~ /\bIDE\b/ } $find->('IDENTIFY text', qr/\xbe(..)/, undef);
    die "$t: IDENTIFY text\n" unless @es == 1; $e{O_ECTEXT} = $v->($es[0][2]);
    my ($ed) = $find->('IDENTIFY data', qr/\xc7\x06(..)\x4a\x44/, 1); $e{R_DATA} = $v->($$ed[2]);
    my $ctl = quotemeta w16($e{R_CTL});
    my ($et) = grep { $$_[0] > $ec && $$_[0] < $ec + 0xC0 } $find->('IDENTIFY end', qr/\xc6\x06$ctl\x3e\x32\xc0\xe8/, undef); $e{O_ECTAIL} = $$et[0];
    my ($en) = grep { $$_[0] > $ec && $$_[0] < $ec + 0xC0 } $find->('IDENTIFY none', qr/\xc6\x06$ctl\x3e\xe9/, undef); $e{O_ECNONE} = $$en[0];
    my $gap = 0x5085; { my $best = 0; while ($orig =~ /(\x00{256,})/g) { if (length $1 > $best && $-[1] > 0x4000) { $best = length $1; $gap = $-[1] } } }
    $e{ORG_NEW} = ($gap + 17) & ~15; my $lim = $gap; $lim++ while $lim < 0x6000 && substr($orig, $lim, 1) eq "\0";

    spit("$w/target.inc", "; found by build_tk.pl in $c->{name}\n" . join('', map { sprintf "%-9s equ 0%04Xh\n", $_, $e{$_} } sort keys %e) . "%define FW_VER '$c->{ver}'\n");
    system($nasm, '-f', 'bin', "-I$w/", '-o', "$w/fw_new.bin", '-l', "$w/fw_new.lst", "$here/fw_lba.asm") == 0 or die "nasm\n";
    my $new = slurp("$w/fw_new.bin"); die "$t: too big\n" if $e{ORG_NEW} + length($new) > $lim;
    my @r = unpack 'v22', $new; my %r; @r{qw(cvt_si cvt_bx cvt_siA cvt_raw uncvt host_main host_isr tag untag heads_bx heads_si lastsec minline tables ec_new fmt_chk rng_std rng_lin keepchk st_save st_rest end_new)} = @r;
    my @ents = unpack 'v5', substr($new, -10);
    substr($fw, $e{ORG_NEW}, length $new) = $new;

    # --- patches -------------------------------------------------------------
    my $n = 0;
    my $call = sub { my ($at, $len, $to) = @_; my $p = "\xe8" . w16($to - $at - 3); my $f = $len - 3;
        $p .= $f >= 4 ? "\xeb" . chr($f - 2) . "\x90" x ($f - 2) : "\x90" x $f; substr($fw, $at, $len) = $p; $n++ };
    my $jmp = sub { my ($at, $to) = @_; substr($fw, $at, 3) = "\xe9" . w16($to - $at - 3); $n++ };
    $call->($$_[0], $$_[1], $r{cvt_si})  for $find->('cvt_si',  qr/\xf7\x74\x04\x89\x45\x03\x8b\xc2\xf6\x74\x03\x0a\x44\x08\x88\x45\x05\xfe\xc4\x88\x65\x02/, 7);
    $call->($$_[0], $$_[1], $r{cvt_bx})  for $find->('cvt_bx',  qr/\xf7\x77\x04\x89\x45\x03\x8b\xc2\xf6\x77\x03\x0a\x47\x08\x88\x45\x05\xfe\xc4\x88\x65\x02/, 4);
    $call->($$_[0], $$_[1], $r{cvt_siA}) for $find->('cvt_siA', qr/\xf7\x74\x04\x89\x45\x0d\x8b\xc2\xf6\x74\x03\x0a\x44\x08\x88\x45\x0f\xfe\xc4\x88\x65\x0c/, 3);
    $call->($$_[0], $$_[1], $r{cvt_raw}) for $find->('cvt_raw', qr/\xf7\xf1\x89\x45\x03\x8b\xc2\xf6\x74\x03\x08\x45\x05\xfe\xc4\x88\x65\x02/, 1);
    $call->($$_[0], $$_[1], $r{uncvt})   for $find->('uncvt',   qr/\x8b\x45\x03\xf7\x64\x04\x8b\xc8\x8a\x45\x05\x24\x0f\xf6\x64\x03\x03\xc1\x83\xd2\x00\x02\x45\x02\x80\xd4\x00\x83\xd2\x00(?:\x2d\x01\x00|\x83\xe8\x01)\x83\xda\x00/, 1);
    $call->($$_[0], $$_[1], $v->($$_[2]) == $e{V_SEL} ? $r{host_main} : $r{host_isr}) for @hm;
    $call->($$_[0], $$_[1], $r{tag}) for @tag;
    $call->($$_[0] + 3, $$_[1] - 3, $r{untag}) for $find->('untag', qr/\x80\xe4\x3f\x8b\xd0\x8a\x0e..\xd3\xc8\x23\x06..\xd3\xea\x8a\x0e..\x8b\x7c\x14\xd1\xef\xd3\xe7\x0b\xc7/, 1);
    $call->($$_[0], $$_[1], $r{heads_bx}) for $find->('heads_bx', qr/\x8a\x47\x02\xfe\xc8/, 1);
    my ($ls) = $find->('last sector', qr/\x8a\x44\x03\x88\x45\x02\x8b\x04\x48\x89\x45\x03\x8a\x44\x02\xfe\xc8\x08\x45\x05/, 1);
    $call->($$ls[0], $$ls[1], $r{lastsec});
    $call->($$_[0], $$_[1], $r{heads_si}) for grep { $$_[0] < $$ls[0] || $$_[0] > $$ls[0] + $$ls[1] } $find->('heads_si', qr/\x8a\x44\x02\xfe\xc8/, 2);
    $call->($$ml[0], 6, $r{minline});
    $jmp->($$tb[0], $r{tables});
    # IDENTIFY: start at word 0 of the buffer and write all 256 words
    for my $o ($ec .. $ec + 0xC0) { if (substr($fw, $o, 2) eq "\xc6\x06" && substr($fw, $o + 4, 1) eq "\xcf") { substr($fw, $o + 4, 1) = "\0"; $n++ } }
    $jmp->($$ed[0], $r{ec_new});
    # command table
    my %h = (0x20 => 0, 0x21 => 0, 0x24 => 0, 0x30 => 1, 0x31 => 1, 0x40 => 2, 0x41 => 2, 0xC0 => 3, 0xC1 => 4); my @o = @e{qw(O_C20 O_C30 O_C40 O_CC0 O_CC1)};
    for (sort { $a <=> $b } keys %h) { die "$t: command $_\n" if $cmd->($_) != $o[$h{$_}]; substr($fw, $ct + 2 * $_, 2) = w16($ents[$h{$_}]); $n++ }
    substr($fw, $ct + 2 * 0xA6, 2) = w16($r{fmt_chk}); $n++;
    # C1h: a hit after a missed first sector never raised the interrupt for the second
    my ($bad) = grep { $$_[0] > $e{O_CC1} } $find->('C1h jump', qr/\x8b\x36..\x8b\x54\x12\xe9(..)/, undef);
    my ($good) = grep { $$_[0] > $e{O_CC1} } $find->('C1h target', qr/\xf6\x06..\x08\x75\x0a\xf6\x06..\x08\x74\xf2\xe9..\x4d\xe8/, undef);
    die "$t: C1h\n" unless $bad && $good && $$bad[0] < $e{O_CC1} + 0x300 && $$good[0] < $$bad[0];
    $jmp->($$bad[0] + 7, $$good[0]);

    # The first drive of a mirror failing for good: the reset was called with the cache line
    # where the drive structure belongs, and wrote over the line lists
    { my ($bad) = $find->("reset call", qr{\x73\x06\xe8(..)\xe8..\x83\xc4\x04\xc3(?=\xb8\x0f\x10)}, 1);
      my ($rst) = $find->("reset entry", qr{\x50\x56\xe8..\xeb\x0c}, 1); my $to = $rel->($$bad[0] + 5, $$bad[2]);
      die "$t: reset\n" if $to != $$rst[0] + 17; substr($fw, $$bad[0] + 3, 2) = w16($$rst[0] - $$bad[0] - 5); $n++ }
    # Write error on a mirror: these exits dropped the saved line pointer instead of restoring it
    for ($find->("write error exit", qr{\x83\xc4\x04\xc3}, 6)) { substr($fw, $$_[0], 4) = "\x59\x5e\xc3\x90"; $n++ }
    # Eviction: the elevator could pick the line just read as the one to reuse, which linked
    # the line to itself and gave the PC the wrong data. Keep it, as the line at V_KEEP is kept.
    $call->($$vic[0] + 4, 4, $r{keepchk});
    # Commands that need a buffer used the first pages of the cache memory (V_BUF). After the first
    # write to a new line those belong to a cached line, and IDENTIFY (and the setup's A8h, AAh, ADh,
    # AEh, B2h, B3h) overwrote its data. Use the spare line, as 2.02 for the DC-680T does. B0h (the
    # ROM image, 80 pages, before the cache is in use) stays on the first pages.
    { my ($sp) = $find->('spare line', qr/\x87\x06(..)\x89\x44\x12/, 1); my $s = quotemeta $$sp[2]; my @b = $find->('buffer page', qr/\xa3$s\xa3(..)/, $c->{buf} ? 1 : 0);
      if (@b) { my $b = quotemeta $b[0][2]; my @u = $find->('buffer page uses', qr/(?:\xa1|\x8b\x16)$b/, $c->{buf});
        for (@u) { substr($fw, $$_[0] + $$_[1] - 2, 2) = $$sp[2]; $n++ } } }
    # The seventh read in a row of 32 or more sectors from sector 0 was cut to 3/5, without an error
    for ($find->('shortened reads', qr/\x83\xfd\x20\x72.\xf6\x06..\x01\x75.\x80\x3e..\x06\x74/, 1)) { substr($fw, $$_[0], 1) = "\xc3"; $n++ }
    # Read retry after a drive error: put the "previous line" pointer back too
    $call->($$sv[0], 6, $r{st_save}); $call->($$rs[0], 6, $r{st_rest});

    # --- streaming reads (fw_stream.asm) ---------------------------------------
    # Not on the ST300ALI: its registers work differently, and nothing can test it.
    if ($c->{chip} != 2) {
        my %s; my $at = ($e{ORG_NEW} + length($new) + 15) & ~15;
        my ($in) = $find->('drive loop', qr/\x53\x51\x55\x56\xbf..\x8b\x2e(..)(\xc6\x06(..)\x01)\x80\x7d\x05\x00\x74/, 1); $s{V_FIRST} = $v->($$in[4]); my $atin = $$in[0] + 11;
        my ($fi) = $find->('send loop', qr/\x5e\x5d\x59\x5b(\x8b\x54\x12)\x02\xd5\x4d\x74\x05\xe8(..)\xeb/, 1); $s{F_HSMID} = $rel->($$fi[0] + 15, $$fi[3]); my $atfi = $$fi[0] + 4;
        die "$t: host set-up\n" if substr($orig, $s{F_HSMID}, 2) ne "\x8a\x26" || substr($orig, $s{F_HSMID} + 13, 1) ne "\xc3";
        $s{V_HSMID} = $v->(substr($orig, $s{F_HSMID} + 2, 2)); die "$t: host set-up\n" if substr($orig, $s{F_HSMID} + 12, 1) ne "\xde";
        my ($dr) = $find->('drive read', qr/\xb4\x20\xe8..\x72.(\x8a\x45\x01\x88\x05)\x8b\x54\x12\x02\xd5\xe8..\xe8(..)\x72.\xe8(..)\x72.\xfa\xc6\x06(..)\x00\x89\x16(..)\xfb\x80\x3e(..)\x01.{58,66}?\xa8\x01\x75.(\xfe\x0d\x75(.)\x80\x0e(..)\x01)\x53\x8b\x5d\x06/, 1);
        my $atdr = $$dr[0] + 7; my $atwt = $$dr[0] + 20; $s{F_IRQW} = $rel->($atwt + 3, $$dr[3]);
        $s{F_DRQW} = $rel->($atwt + 8, $$dr[4]); @s{qw(R_COL R_PAGE V_READ)} = map { $v->($_) } @$dr[5, 6, 10]; my $atnx = $$dr[0] + $$dr[1] - 13;
        die "$t: drive read\n" if $v->($$dr[7]) != $s{V_FIRST} || substr($orig, $atnx, 3) ne "\xfe\x0d\x75" || $atnx + 4 + unpack('c', $$dr[9]) != $atwt;
        my ($sl) = $find->('send step', qr/\xfe\xc5\x42\x3a\x2e(..)\x75.\x8b\x74\x0c\x8b\x54\x12\x32\xed\x43\x43\x81\xe3\xfe\x1f\x75\x04\xff\x06(..)\xf6\x06(..)\x08\x75\x0a\xf6\x06(..)\x08\x74\xf2\xe9(..)\x0b\xed\x74.\xff\x0e(..)/, 1);
        @s{qw(V_SPL V_TAG R_DONE V_DC V_LEFT)} = map { $v->($_) } @$sl[2, 3, 4, 5, 7]; $s{F_HOSTAB} = $rel->($$sl[0] + $$sl[1] - 8, $$sl[6]);
        die "$t: tag\n" if $s{V_TAG} != $v->($$in[2]); die "$t: abort\n" if substr($orig, $s{F_HOSTAB}, 6) ne "\xc6\x06" . w16($e{R_CTL}) . "\x3e\xe9";
        my ($hh) = $find->('cache lines', qr/\x8b\xbc(..)\x0b\xff\x74.\x39\x45\x10/, undef); $s{T_HASH} = $v->($$hh[2]);
        spit("$w/target.inc", slurp("$w/target.inc") . "; streaming reads\n" . sprintf("%-9s equ 0%04Xh\n", 'ORG_STR', $at) . sprintf("%-9s equ 0%04Xh\n", 'RAM_STR', $c->{ram}) . join('', map { sprintf "%-9s equ 0%04Xh\n", $_, $s{$_} } sort keys %s));
        system($nasm, '-f', 'bin', "-I$w/", '-o', "$w/fw_str.bin", '-l', "$w/fw_str.lst", "$here/fw_stream.asm") == 0 or die "nasm\n";
        my $str = slurp("$w/fw_str.bin"); die "$t: too big\n" if $at + length($str) > $lim; my ($init, $begin, $wait, $next, $fin) = unpack 'v5', $str;
        # the RAM must not be used by the original
        for my $a ($c->{ram} .. $c->{ram} + 15) { my $p = quotemeta w16($a); die sprintf "%s: RAM %04X is in use\n", $t, $a if $orig =~ /(?:[\x80-\x8b\xc6\xc7\xf6\xf7\xfe\xff\x00-\x3b][\x06\x0e\x16\x1e\x26\x2e\x36\x3e]|[\xa0-\xa3])$p/s }
        substr($fw, $at, length $str) = $str; $new .= "\0" x ($at - $e{ORG_NEW} - length $new) . $str;
        $call->($atin, 5, $init); $call->($atfi, 3, $fin); $call->($atdr, 5, $begin); $call->($atwt, 3, $wait); substr($fw, $atwt + 5, 5) = "\xeb\x03\x90\x90\x90";
        $call->($atnx, 3, $next); substr($fw, $atnx + 3, 6) = "\x75" . chr(($atwt - $atnx - 5) & 255) . "\xeb\x02\x90\x90";
        printf "   streaming reads: %d bytes at %04X\n", length $str, $at;
    }

    substr($fw, 0x5FFF, 1) = "\0"; substr($fw, 0x5FFF, 1) = chr((-sum8($fw)) & 255);
    printf "   firmware: %d places patched, %d bytes of new code at %04X, %d bytes left\n", $n, length $new, $e{ORG_NEW}, $lim - $e{ORG_NEW} - length $new;
    substr($img, 0xA000) = $fw;

    if (-e "$here/bios.pl") { require "$here/bios.pl"; $img = patch_bios($t, $c, $img, $w, $here, $nasm) }
    die "$t: checksum\n" if sum8(substr($img, 0, 0xA000)) || sum8(substr($img, 0xA000));
    mkdir "$here/../ROM"; my $out = "$here/../ROM/$c->{out}";
    if ($c->{odd}) { spit("$out\_U28_even.bin", join '', map { substr($img, 2 * $_, 1) } 0 .. 32767); spit("$out\_U26_odd.bin", join '', map { substr($img, 2 * $_ + 1, 1) } 0 .. 32767) }
    spit("$w/$t.bin", $img); spit("$out.bin", $img) unless $c->{odd};
    print "   MD5 ", md5_hex($img), "\n";
}
