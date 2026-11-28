#!/bin/sh
# Regression tests for v001. Compares stdout and exit status against golden files.
set -u
cd "$(dirname "$0")/.."
BIN=bin/v001
[ -x "$BIN" ] || { echo "missing $BIN -- run ./build.sh first" >&2; exit 1; }

pass=0
fail=0
for src in tests/language/*/*.v; do
	name=$(basename "$src" .v)
	dir=$(dirname "$src")
	want_out="$dir/$name.out"
	want_rc_file="$dir/$name.rc"
	want_rc=0
	[ -f "$want_rc_file" ] && want_rc=$(cat "$want_rc_file")

	got_out=$("$BIN" "$src" 2>&1)
	got_rc=$?
	got_out=$(printf '%s\n' "$got_out" | tr -d '\r')
	want_out_text=$(tr -d '\r' < "$want_out")

	if [ "$got_out" = "$want_out_text" ] && [ "$got_rc" -eq "$want_rc" ]; then
		printf 'PASS  %-10s (rc=%s)\n' "$name" "$got_rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %s (want rc=%s, got rc=%s)\n' "$name" "$want_rc" "$got_rc"
		printf '%s\n' "$got_out" | sed 's/^/      got: /'
		fail=$((fail + 1))
	fi
done

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
