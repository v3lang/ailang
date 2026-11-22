#!/bin/sh
# Build the v001 interpreter as a freestanding Mach-O executable for macOS
# x86_64. Requires Xcode command-line tools (clang + ld); must run on macOS.
# Raw Darwin syscalls are private ABI: this target is experimental.
set -e
cd "$(dirname "$0")"
if [ "$(uname -s)" != Darwin ]; then
	echo "build_macos.sh requires macOS (clang/ld Mach-O toolchain)" >&2
	exit 1
fi
CC=${CC:-clang}
LD=${LD:-ld}
OBJDIR=bin/obj-macos
mkdir -p "$OBJDIR"
MODULES="data rt rt_darwin lexer parser structs astdump eval main start_darwin"
for m in $MODULES; do
	python3 vlib/compiler/machofix.py "vlib/compiler/$m.s" > "$OBJDIR/$m.s"
	$CC -arch x86_64 -c -o "$OBJDIR/$m.o" "$OBJDIR/$m.s"
done
link() {
	$LD -arch x86_64 -e _start -no_pie "$@" -o bin/v001-macos \
		"$OBJDIR/data.o" "$OBJDIR/rt.o" "$OBJDIR/rt_darwin.o" \
		"$OBJDIR/lexer.o" "$OBJDIR/parser.o" "$OBJDIR/structs.o" \
		"$OBJDIR/astdump.o" "$OBJDIR/eval.o" "$OBJDIR/main.o" \
		"$OBJDIR/start_darwin.o"
}
SDKVER=$(xcrun --show-sdk-version 2>/dev/null || echo 10.13)
if ! link -platform_version macos 10.13 "$SDKVER" 2>/tmp/v001-macos-link.log; then
	echo "ld -platform_version failed, retrying with -macosx_version_min" >&2
	link -macosx_version_min 10.13
fi
if command -v codesign >/dev/null 2>&1; then
	codesign --force --sign - bin/v001-macos >/dev/null 2>&1 || true
fi
echo "built bin/v001-macos (experimental; Intel or Rosetta 2)"
