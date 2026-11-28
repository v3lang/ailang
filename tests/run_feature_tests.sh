#!/bin/bash
# 里程碑 4 功能回归：动态数组、结构体、文件 IO、argv。
set -u
cd "$(dirname "$0")/.." || exit 1
exe=./bin/v001
fail=0

# Expected files are stored with LF; Git on Windows may check them out with
# CRLF. Compare normalized text so the same fixtures run on Linux and Windows.
same_text() {
	diff -q <(tr -d '\r' < "$1") <(tr -d '\r' < "$2") >/dev/null 2>&1
}

for name in array struct struct_types float_types zero_values struct_zero struct_array_zero fileio for_c multi_index; do
	$exe "tests/features/$name.v" > /tmp/v001_feat_$name.txt 2>&1
	rc=$?
	if [ "$rc" -ne 0 ] || ! same_text "/tmp/v001_feat_$name.txt" "tests/features/$name.out"; then
		echo "FAIL  $name (rc=$rc)"
		diff "tests/features/$name.out" "/tmp/v001_feat_$name.txt" | head -5
		fail=$((fail + 1))
	else
		echo "PASS  $name"
	fi
done
$exe tests/features/args.v alpha beta > /tmp/v001_feat_args.txt 2>&1
rc=$?
if [ "$rc" -ne 0 ] || ! same_text /tmp/v001_feat_args.txt tests/features/args.out; then
	echo "FAIL  args (rc=$rc)"
	diff tests/features/args.out /tmp/v001_feat_args.txt | head -5
	fail=$((fail + 1))
else
	echo "PASS  args"
fi
if [ "$fail" -eq 0 ]; then
	echo "11 passed, 0 failed (arrays / structs / scalar types / zero values / struct zero fields / struct array fields / floats / file IO / for / multi-index / argv)"
fi
exit "$fail"
