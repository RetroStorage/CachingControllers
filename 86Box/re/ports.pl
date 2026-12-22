# list every port access: resolve DX by scanning back
my($f)=@ARGV; open F,$f; my @l=<F>; my %p;
for my $i(0..$#l){ $_=$l[$i]; next unless /^(\S+)\s+\S+\s+(?:rep\S* )?(in|out|ins|outs)([bw]?)\b\s*(.*?)\s*$/; my($a,$op,$w,$r)=($1,$2,$3,$4);
 my $port='dx?'; if($r=~/0x([0-9a-f]+)/){$port=sprintf"%02x",hex $1}else{ for my $j(1..14){ if($l[$i-$j]=~/mov dx,0x([0-9a-f]+)/){$port=sprintf"%02x*",hex$1;last} } }
 my $sz=($w eq'w'||$r=~/ax/)?'w':'b'; push @{$p{$port}{"$op.$sz"}}, substr($a,4); }
for my $p(sort keys %p){for(sort keys %{$p{$p}}){printf "%-5s %-7s n=%-3d %s\n",$p,$_,scalar@{$p{$p}{$_}},join' ',@{$p{$p}{$_}}[0..($#{$p{$p}{$_}}>23?23:$#{$p{$p}{$_}})]}}
