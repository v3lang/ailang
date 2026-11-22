#!/bin/sh
# Build the v001 interpreter for FreeBSD / OpenBSD / NetBSD x86_64.
# This produces a static ELF with BSD syscall numbers. It can be cross-linked
# with GNU as/ld on Linux for syntax/ABI checks, but the resulting binary must
# run on a BSD kernel (do NOT execute it on Linux).
set -e
cd "$(dirname "$0")"
AS=${AS:-as}
LD=${LD:-ld}
ASFLAGS=${ASFLAGS:---64}
OBJDIR=bin/obj-bsd
mkdir -p "$OBJDIR"
MODULES="data rt rt_bsd lexer parser structs astdump eval main start_bsd"
for m in $MODULES; do
	$AS $ASFLAGS -I vlib/compiler -o "$OBJDIR/$m.o" "vlib/compiler/$m.s"
done
$LD -o bin/v001-bsd \
	"$OBJDIR/data.o" "$OBJDIR/rt.o" "$OBJDIR/rt_bsd.o" \
	"$OBJDIR/lexer.o" "$OBJDIR/parser.o" "$OBJDIR/structs.o" \
	"$OBJDIR/astdump.o" "$OBJDIR/eval.o" "$OBJDIR/main.o" \
	"$OBJDIR/start_bsd.o"
echo "built bin/v001-bsd (FreeBSD/OpenBSD/NetBSD)"
