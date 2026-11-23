#!/bin/sh
# Negative/diagnostic tests: verify that errors go to stderr (never stdout),
# and that vgen's compile-time capacity limits fail cleanly instead of silently
# overwriting its state arrays. These are deliberately outside the golden-file
# suites because they assert channel separation and exit status, not exact text.
set -u
cd "$(dirname "$0")/.."
[ -x bin/v001 ] || { echo "missing bin/v001 -- run ./build.sh" >&2; exit 1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

if [ ! -x bin/vgen ]; then
	python3 vlib/compiler/vc.py examples/compiler/vgen.v > "$tmp/vgen.s" || exit 1
	as --64 -I vlib/compiler -o "$tmp/vgen.o" "$tmp/vgen.s" || exit 1
	ld -o bin/vgen "$tmp/vgen.o" bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || exit 1
fi

pass=0
fail=0

check() {
	name=$1
	want_rc=$2
	want_err=$3
	want_out=$4
	shift 4
	"$@" > "$tmp/out" 2> "$tmp/err"
	rc=$?
	got_out=$(cat "$tmp/out")
	got_err=$(cat "$tmp/err")
	if [ "$rc" -eq "$want_rc" ] && [ "$got_out" = "$want_out" ] && \
	   printf '%s' "$got_err" | grep -q "$want_err"; then
		printf 'PASS  %-16s rc=%s\n' "$name" "$rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-16s (want rc=%s got rc=%s)\n' "$name" "$want_rc" "$rc"
		printf '      stdout: %s\n' "$got_out"
		printf '      stderr: %s\n' "$got_err"
		fail=$((fail + 1))
	fi
}

# 1. Missing source file: stderr only, no partial stdout.
check missing_source 2 'cannot read file' '' ./bin/v001 "$tmp/does-not-exist.v"

# 2. Runtime error on immutable assignment: stderr only.
check immutable_error 2 'cannot assign to immutable' '' ./bin/v001 tests/language/diagnostics/err_immut.v

# 3. eprintln goes to stderr while println stays on stdout.
check channel_split 0 'diagnostic line' 'normal output' ./bin/v001 tests/language/basics/eprint.v

# 4. vgen rejects a source with no fn main() and emits no assembly.
: > "$tmp/empty.v"
check no_main 1 'no fn main() found' '' ./bin/vgen "$tmp/empty.v"

# 5. vgen rejects >64 locals in one function.
{
	printf 'fn main() {\n'
	i=0
	while [ "$i" -lt 65 ]; do
		printf '\tx%s := 0\n' "$i"
		i=$((i + 1))
	done
	printf '\tprintln(x64)\n}\n'
} > "$tmp/locals.v"
check too_many_locals 1 'too many local variables' '' ./bin/vgen "$tmp/locals.v"

# 6. vgen rejects functions with more than 3 parameters.
cat > "$tmp/four.v" <<'EOF'
fn f(a int, b int, c int, d int) int { return a }
fn main() { println(f(1, 2, 3, 4)) }
EOF
check four_params_vgen 1 'at most 3 parameters' '' ./bin/vgen "$tmp/four.v"

# 8. Narrow integer casts reject out-of-range literals at runtime.
check overflow_cast 2 'integer overflow' '' ./bin/v001 tests/negative/overflow_cast.v

# 9. Narrow integer arithmetic rejects overflow instead of wrapping.
check overflow_add 2 'integer overflow' '' ./bin/v001 tests/negative/overflow_add.v

# 7. The AOT frontend rejects the same four-parameter function.
check four_params_aot 2 'at most 3 parameters' '' vlib/compiler/vcc-asm.sh "$tmp/four.v" "$tmp/four"

echo ""
if [ "$fail" -eq 0 ]; then
	echo "$pass passed, 0 failed (stderr / capacity limits)"
else
	echo "$fail of $pass failed"
fi
exit "$fail"
