#!/bin/sh
# Compile a .v file into a standalone, libc-free ELF.
# usage: vlib/compiler/vcc.sh examples/hello.v [bin/hello]
set -e
cd "$(dirname "$0")/../.."
src="$1"
out="${2:-bin/$(basename "$src" .v)}"
[ -f bin/obj/rt.o ] || ./build.sh
mkdir -p bin/obj "$(dirname "$out")"
python3 vlib/compiler/vc.py "$src" > bin/obj/aot_tmp.s
as --64 -I vlib/compiler -o bin/obj/aot_tmp.o bin/obj/aot_tmp.s
ld -o "$out" bin/obj/aot_tmp.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
echo "compiled $src -> $out"
