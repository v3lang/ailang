#!/bin/sh
# Compile a .v file into a standalone, libc-free executable.
# usage: vlib/compiler/vcc-asm.sh examples/basics/hello.v [bin/hello]
# target: V001_TARGET=linux|bsd|darwin (default: host uname)
set -e
AS=${AS:-as}
LD=${LD:-ld}
CC=${CC:-clang}
cd "$(dirname "$0")/../.."
src="$1"
out="${2:-bin/$(basename "$src" .v)}"
target=${V001_TARGET:-$(uname -s)}
mkdir -p "$(dirname "$out")"

python3 vlib/compiler/vc.py "$src" > bin/aot_tmp.s

case "$target" in
Linux|linux)
	[ -f bin/obj/rt.o ] || ./build.sh
	$AS --64 -I vlib/compiler -o bin/aot_tmp.o bin/aot_tmp.s
	$LD -o "$out" bin/aot_tmp.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
	;;
FreeBSD|OpenBSD|NetBSD|BSD|bsd)
	[ -f bin/obj-bsd/rt.o ] || ./build_bsd.sh
	$AS --64 -I vlib/compiler -o bin/aot_tmp.o bin/aot_tmp.s
	$LD -o "$out" bin/aot_tmp.o bin/obj-bsd/rt.o bin/obj-bsd/rt_bsd.o bin/obj-bsd/data.o
	;;
Darwin|macOS|darwin|macos)
	[ -f bin/obj-macos/rt.o ] || ./build_macos.sh
	python3 vlib/compiler/machofix.py bin/aot_tmp.s > bin/aot_tmp.macos.s
	$CC -arch x86_64 -c -o bin/aot_tmp.o bin/aot_tmp.macos.s
	$LD -arch x86_64 -e _start -no_pie -o "$out" \
		bin/aot_tmp.o bin/obj-macos/rt.o bin/obj-macos/rt_darwin.o bin/obj-macos/data.o
	;;
*)
	echo "vcc: unsupported target $target" >&2
	exit 1
	;;
esac
echo "compiled $src -> $out ($target)"
