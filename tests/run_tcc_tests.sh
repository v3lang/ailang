#!/usr/bin/env sh
# Regression tests for the experimental TCC/C backend.
#
# By default this uses `tcc`; set TCC=/path/to/tcc.  For a quick C-syntax
# check on a machine without TinyCC, TCC=gcc also works because the generated
# code is plain C99.
#
# Usage:
#   tests/run_tcc_tests.sh
#   TCC=gcc tests/run_tcc_tests.sh

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CC=${TCC:-tcc}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/vlang-tcc-tests-XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

if ! command -v "$CC" >/dev/null 2>&1; then
    echo "error: compiler '$CC' not found; set TCC=/path/to/tcc" >&2
    exit 2
fi

CASES="
tests/language/basics/hello.v
tests/language/basics/t1.v
tests/language/basics/t2.v
tests/language/basics/t3.v
tests/language/basics/fib.v
tests/language/basics/fizzbuzz.v
tests/language/basics/strings.v
tests/language/basics/loopctl.v
tests/language/basics/decl.v
tests/language/basics/core.v
tests/language/basics/exit42.v
tests/language/basics/eprint.v
tests/features/array.v
tests/features/struct_aot.v
tests/features/struct_types.v
tests/features/float_types.v
tests/features/zero_values.v
tests/features/struct_zero.v
tests/features/struct_array_zero.v
tests/features/fileio.v
tests/features/for_c.v
tests/features/multi_index.v
"

pass=0
fail=0
for rel in $CASES; do
    src="$ROOT/$rel"
    name=$(basename "$rel" .v)
    cfile="$TMP/$name.c"
    exe="$TMP/$name.exe"

    if ! python3 "$ROOT/vlib/compiler/vtcc.py" "$src" -o "$cfile"; then
        echo "FAIL(generate) $rel"
        fail=$((fail + 1))
        continue
    fi
    if ! "$CC" -std=c99 -w -O0 -o "$exe" "$cfile" 2>"$TMP/$name.cc.err"; then
        echo "FAIL(compile) $rel"
        sed -n '1,6p' "$TMP/$name.cc.err"
        fail=$((fail + 1))
        continue
    fi

    want=$("$ROOT/bin/v001" "$src" 2>&1)
    wrc=$?
    got=$("$exe" 2>&1)
    grc=$?
    if [ "$want" = "$got" ] && [ "$wrc" -eq "$grc" ]; then
        pass=$((pass + 1))
    else
        echo "FAIL(run) $rel (interpreter rc=$wrc, C rc=$grc)"
        printf '%s\n' "$want" >"$TMP/want.txt"
        printf '%s\n' "$got" >"$TMP/got.txt"
        diff -u "$TMP/want.txt" "$TMP/got.txt" | sed -n '1,8p'
        fail=$((fail + 1))
    fi
done

# argv is a special case: the interpreter prepends the source path, and since
# the C backend stopped prepending it the compiled program sees the same argv
# when we pass the source path ourselves.
rel="tests/features/args.v"
src="$ROOT/$rel"
exe="$TMP/args.exe"
python3 "$ROOT/vlib/compiler/vtcc.py" "$src" -o "$TMP/args.c" || fail=$((fail + 1))
"$CC" -std=c99 -w -O0 -o "$exe" "$TMP/args.c" || fail=$((fail + 1))
want=$("$ROOT/bin/v001" "$src" alpha beta 2>&1)
wrc=$?
got=$("$exe" "$src" alpha beta 2>&1)
grc=$?
if [ "$want" = "$got" ] && [ "$wrc" -eq "$grc" ]; then
    pass=$((pass + 1))
else
    echo "FAIL(run) $rel (interpreter rc=$wrc, C rc=$grc)"
    fail=$((fail + 1))
fi

echo "$pass passed, $fail failed (compiler: $CC)"
[ "$fail" -eq 0 ]
