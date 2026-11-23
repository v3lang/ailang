#!/bin/sh
# Platform portability checks that can run on Linux without a BSD/macOS host.
# They verify the BSD build links as static ELF, that BSD syscall numbers and
# carry-flag error checks are present, and that the Mach-O translator emits
# the expected sections without GNU include/note directives.
set -u
cd "$(dirname "$0")/.."
if ! command -v objdump >/dev/null 2>&1; then
	echo "run_platform_tests.sh: objdump not found" >&2
	exit 1
fi
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM
pass=0
fail=0
ok() { printf 'PASS  %-18s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL  %-18s %s\n' "$1" "$2"; fail=$((fail + 1)); }

# 1. Build scripts are syntactically valid POSIX shell.
if sh -n build_bsd.sh && sh -n build_macos.sh && \
   sh -n vlib/compiler/vcc-asm.sh && sh -n tests/run_platform_tests.sh; then
	ok shell_syntax
else
	bad shell_syntax "sh -n failed"
fi

# 2. BSD interpreter links as a static ELF (cross-link only; never run here).
if ./build_bsd.sh >"$tmp/bsd.log" 2>&1 && \
   file bin/v001-bsd | grep -q 'ELF 64-bit.*x86-64.*statically linked'; then
	ok bsd_elf_build
else
	bad bsd_elf_build "$(tail -2 "$tmp/bsd.log" 2>/dev/null)"
fi

# 3. BSD runtime uses BSD numbers (write=4, open=5, close=6, exit=1) and CF checks.
if objdump -d bin/obj-bsd/rt_bsd.o >"$tmp/bsd.dis" 2>&1 && \
   grep -q 'mov    $0x4,%rax' "$tmp/bsd.dis" && \
   grep -q 'mov    $0x5,%rax' "$tmp/bsd.dis" && \
   grep -q 'mov    $0x6,%rax' "$tmp/bsd.dis" && \
   grep -q 'mov    $0x1,%rax' "$tmp/bsd.dis" && \
   grep -q 'jb ' "$tmp/bsd.dis"; then
	ok bsd_syscall_abi
else
	bad bsd_syscall_abi "missing BSD syscall number or carry check"
fi

# 4. AOT target selection produces a BSD static ELF.
if V001_TARGET=bsd vlib/compiler/vcc-asm.sh tests/language/basics/hello.v bin/hello-bsd >"$tmp/aot.log" 2>&1 && \
   file bin/hello-bsd | grep -q 'ELF 64-bit.*x86-64.*statically linked'; then
	ok bsd_aot_build
else
	bad bsd_aot_build "$(tail -2 "$tmp/aot.log" 2>/dev/null)"
fi

# 5. Mach-O translation: sections, no GNU note/include, Darwin syscall class.
if python3 vlib/compiler/machofix.py vlib/compiler/data.s >"$tmp/data.macho.s" && \
python3 vlib/compiler/machofix.py vlib/compiler/rt_darwin.s >"$tmp/rt.macho.s" && \
python3 vlib/compiler/machofix.py vlib/compiler/start_darwin.s >"$tmp/start.macho.s" && \
grep -q '.section __DATA,__bss' "$tmp/data.macho.s" && \
grep -q '.section __TEXT,__text' "$tmp/start.macho.s" && \
grep -q '0x2000004' "$tmp/rt.macho.s" && \
! grep -q '.note.GNU-stack' "$tmp/data.macho.s" "$tmp/rt.macho.s" && \
! grep -q '^.*\.include' "$tmp/data.macho.s" "$tmp/rt.macho.s" "$tmp/start.macho.s"; then
	ok macho_translation
else
	bad macho_translation "unexpected Mach-O output"
fi

# 6. Exact 1 MiB read does not write one byte past the bump buffer.
if [ ! -x bin/v001 ]; then
	./build.sh >"$tmp/build.log" 2>&1
fi
python3 - "$tmp" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
(d / "one_mib.txt").write_bytes(b"a" * 1048576)
(d / "one_mib.v").write_text(
    "fn main() {\n\ts := read_file('" + str(d / "one_mib.txt") + "')\n\tprintln(s.len)\n}\n",
    encoding="utf-8",
)
PY
if [ "$(./bin/v001 "$tmp/one_mib.v")" = 1048576 ]; then
	ok one_mib_read
else
	bad one_mib_read "expected 1048576"
fi

echo ""
if [ "$fail" -eq 0 ]; then
	echo "$pass passed, 0 failed (BSD ELF / Mach-O translation)"
else
	echo "$fail of $pass failed"
fi
exit "$fail"
