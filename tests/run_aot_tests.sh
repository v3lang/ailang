#!/bin/sh
# AOT tests: compile every success case to a standalone ELF, run it, and
# compare stdout/exit code with the interpreter on the same source.
set -u
cd "$(dirname "$0")/.."
[ -x bin/v001 ] || { echo "missing bin/v001 -- run ./build.sh" >&2; exit 1; }

mkdir -p bin/aot
pass=0
fail=0
for name in hello t1 t2 t3 fib fizzbuzz strings loopctl decl core exit42 eprint; do
	src="tests/language/basics/$name.v"
	out="bin/aot/$name"
	if ! vlib/compiler/vcc-asm.sh "$src" "$out" >/dev/null 2>&1; then
		printf 'FAIL  %-8s compile error\n' "$name"
		fail=$((fail + 1))
		continue
	fi

	want=$("./bin/v001" "$src" 2>&1)
	want_rc=$?
	got=$("$out" 2>&1)
	got_rc=$?
	if [ "$got" = "$want" ] && [ "$got_rc" -eq "$want_rc" ]; then
		printf 'PASS  %-8s rc=%s\n' "$name" "$got_rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-8s (want rc=%s got rc=%s)\n' "$name" "$want_rc" "$got_rc"
		fail=$((fail + 1))
	fi
done

# milestone 5: arrays, structs and file IO through the AOT backend
for src in tests/features/array.v tests/features/struct_aot.v tests/features/struct_types.v tests/features/float_types.v tests/features/zero_values.v tests/features/struct_zero.v tests/features/struct_array_zero.v tests/features/fileio.v tests/features/for_c.v tests/features/multi_index.v; do
	name=$(basename "$src" .v)
	out="bin/aot/feat_$name"
	if ! vlib/compiler/vcc-asm.sh "$src" "$out" >/dev/null 2>&1; then
		printf 'FAIL  %-8s compile error\n' "feat_$name"
		fail=$((fail + 1))
		continue
	fi
	want=$("./bin/v001" "$src" 2>&1)
	want_rc=$?
	got=$("$out" 2>&1)
	got_rc=$?
	if [ "$got" = "$want" ] && [ "$got_rc" -eq "$want_rc" ]; then
		printf 'PASS  %-8s rc=%s\n' "feat_$name" "$got_rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-8s (want rc=%s got rc=%s)\n' "feat_$name" "$want_rc" "$got_rc"
		printf '%s\n' "$want" > /tmp/v001_aot_want.txt
		printf '%s\n' "$got" > /tmp/v001_aot_got.txt
		diff /tmp/v001_aot_want.txt /tmp/v001_aot_got.txt | head -5
		fail=$((fail + 1))
	fi
done

# argv semantics must match the interpreter exactly: arg(0)=program, arg(1)=source,
# arg(2) and later are user arguments.
if vlib/compiler/vcc-asm.sh tests/features/args.v bin/aot/args >/dev/null 2>&1; then
	want=$("./bin/v001" tests/features/args.v alpha beta 2>&1)
	want_rc=$?
	got=$(bin/aot/args alpha beta 2>&1)
	got_rc=$?
	if [ "$got" = "$want" ] && [ "$got_rc" -eq "$want_rc" ]; then
		printf 'PASS  %-8s rc=%s\n' "args" "$got_rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-8s argv mismatch (want rc=%s got rc=%s)\n' "args" "$want_rc" "$got_rc"
		fail=$((fail + 1))
	fi
else
	printf 'FAIL  %-8s compile error\n' "args"
	fail=$((fail + 1))
fi

# immutability must be rejected at compile time
if vlib/compiler/vcc-asm.sh tests/language/diagnostics/err_immut.v bin/aot/err_immut >/dev/null 2>&1; then
	printf 'FAIL  %-8s immutable assignment compiled\n' "err_immut"
	fail=$((fail + 1))
else
	printf 'PASS  %-8s rejected at compile time\n' "err_immut"
	pass=$((pass + 1))
fi

# the produced binary must be statically linked with no interpreter
if ldd bin/aot/hello 2>&1 | grep -q "not a dynamic executable"; then
	printf 'PASS  %-8s static ELF, no dependencies\n' "static"
	pass=$((pass + 1))
else
	printf 'FAIL  %-8s dynamic dependencies found\n' "static"
	fail=$((fail + 1))
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
