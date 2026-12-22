#!/bin/bash
# Builds PCACHE.MPD with Open Watcom. Run it in Git Bash.
cd "$(dirname "$0")" || exit 1
export WATCOM='C:\WATCOM' PATH=/c/WATCOM/binnt:$PATH
export INCLUDE='C:\WATCOM\h;C:\WATCOM\h\nt;C:\WATCOM\h\nt\ddk'
mkdir -p obj
# -ei: enums as 32 bits, as in Windows. Without it the structures do not match.
wcc386 -zq -ei -bt=nt -3s -mf -s -zl -zls -oxs -oi -wx $DEFS '-fo=obj\pcache.obj' pcache.c </dev/null || exit 1
wlink '@pcache.lnk' </dev/null || exit 1
perl fixpe.pl PCACHE.MPD || exit 1
ls -l PCACHE.MPD
