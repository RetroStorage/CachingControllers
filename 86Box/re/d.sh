#!/bin/bash
# d.sh image start end : compact listing
awk -v s=$((16#$2)) -v e=$((16#$3)) '{a=strtonum("0x"$1)} a>=s && a<e {x=substr($1,5);sub(/^[^ ]+ +[^ ]+ +/,"");gsub(/0x/,"");gsub(/byte |short /,"");print x" "$0}' $1.lst
