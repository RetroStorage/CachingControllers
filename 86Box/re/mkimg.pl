# interleave E/O pairs -> 32K code images in re/; strip to top 16K of each chip
use strict; my $o="../../Origonal";
my %s=(fw12=>["$o/promise-4030vl-bios-v1-2/4030vl-p43102-e.bin","$o/promise-4030vl-bios-v1-2/4030vl-p43102-o.bin"],
fw23=>["$o/dc4030vl-1-43205/p43205-e.BIN","$o/dc4030vl-1-43205/p43205-o.BIN"],
fw450=>["$o/promise-dc4030vl-2-lba-bios/Promise DC4030VL-2 E R4.50.BIN","$o/promise-dc4030vl-2-lba-bios/Promise DC4030VL-2 O R4.50.BIN"],
fw46=>["$o/eide-4030-r4-6-bios/4030_R4.6_EVEN.bin","$o/eide-4030-r4-6-bios/4030_R4.6_ODD.bin"],
fw420=>["$o/dc420roms/DC420 Firmware E.BIN","$o/dc420roms/DC420 Firmware O.BIN"]);
for my $n(sort keys %s){ my @d=map{open my $f,'<:raw',$_ or die "$_: $!";local $/;my $x=<$f>;substr($x,-16384)}@{$s{$n}};
my $img=join'',map{substr($d[0],$_,1).substr($d[1],$_,1)}0..16383; my $sum=0;$sum+=$_ for unpack'v*',$img;
open my $f,'>:raw',"$n.bin";print $f $img;printf "%s sum=%04x ver=%s\n",$n,$sum&0xffff,unpack('H*',substr($img,0x40,5));}
