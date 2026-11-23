#!/bin/sh
# vgen tests: build examples/compiler/vgen.v with the Python AOT frontend, compile every
# core/feature case with vgen, compare stdout/exit code with the interpreter,
# then verify the generated code generator reaches a fixed point.
set -u
cd "$(dirname "$0")/.."
[ -x bin/v001 ] || { echo "missing bin/v001 -- run ./build.sh" >&2; exit 1; }

mkdir -p bin/vgen_out

python3 vlib/compiler/vc.py examples/compiler/vgen.v > bin/vgen_out/vgen.s || exit 1
as --64 -I vlib/compiler -o bin/vgen_out/vgen.o bin/vgen_out/vgen.s || exit 1
ld -o bin/vgen bin/vgen_out/vgen.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || exit 1

pass=0
fail=0

run_case() {
	name=$1
	src=$2
	s=$3
	o=$4
	b=$5
	./bin/vgen "$src" > "$s" || {
		printf 'FAIL  %-10s vgen failed\n' "$name"
		fail=$((fail + 1))
		return
	}
	as --64 -I vlib/compiler -o "$o" "$s" || {
		printf 'FAIL  %-10s assembler failed\n' "$name"
		fail=$((fail + 1))
		return
	}
	ld -o "$b" "$o" bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || {
		printf 'FAIL  %-10s linker failed\n' "$name"
		fail=$((fail + 1))
		return
	}
	want=$("./bin/v001" "$src" 2>&1)
	want_rc=$?
	got=$("$b" 2>&1)
	got_rc=$?
	if [ "$got" = "$want" ] && [ "$got_rc" -eq "$want_rc" ]; then
		printf 'PASS  %-10s rc=%s\n' "$name" "$got_rc"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-10s (want rc=%s got rc=%s)\n' "$name" "$want_rc" "$got_rc"
		fail=$((fail + 1))
	fi
}

for name in hello t1 t2 t3 fib fizzbuzz strings loopctl decl core exit42 eprint; do
	run_case "$name" "tests/language/basics/$name.v" \
		"bin/vgen_out/$name.s" "bin/vgen_out/$name.o" "bin/vgen_out/$name"
done

for src in tests/features/array.v tests/features/struct_aot.v tests/features/fileio.v tests/features/for_c.v tests/features/multi_index.v tests/features/zero_values.v tests/features/struct_zero.v tests/features/struct_array_zero.v examples/features/string_fn.v; do
	name=$(basename "$src" .v)
	run_case "feat_$name" "$src" \
		"bin/vgen_out/feat_$name.s" "bin/vgen_out/feat_$name.o" "bin/vgen_out/feat_$name"
done

# argv must match the interpreter: program, source, then user args.
./bin/vgen tests/features/args.v > bin/vgen_out/args.s || fail=$((fail + 1))
as --64 -I vlib/compiler -o bin/vgen_out/args.o bin/vgen_out/args.s || fail=$((fail + 1))
ld -o bin/vgen_out/args bin/vgen_out/args.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || fail=$((fail + 1))
want=$("./bin/v001" tests/features/args.v alpha beta 2>&1)
want_rc=$?
got=$(bin/vgen_out/args alpha beta 2>&1)
got_rc=$?
if [ "$got" = "$want" ] && [ "$got_rc" -eq "$want_rc" ]; then
	printf 'PASS  %-10s rc=%s\n' "args" "$got_rc"
	pass=$((pass + 1))
else
	printf 'FAIL  %-10s argv mismatch (want rc=%s got rc=%s)\n' "args" "$want_rc" "$got_rc"
	fail=$((fail + 1))
fi

# self-hosting: vgen -> vgen2 -> vgen3, then compare the two generated assembly
# files byte for byte; a stable fixed point means code generation is complete.
./bin/vgen examples/compiler/vgen.v > bin/vgen_out/self1.s || fail=$((fail + 1))
as --64 -I vlib/compiler -o bin/vgen_out/self1.o bin/vgen_out/self1.s || fail=$((fail + 1))
ld -o bin/vgen_out/vgen2 bin/vgen_out/self1.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || fail=$((fail + 1))
./bin/vgen_out/vgen2 examples/compiler/vgen.v > bin/vgen_out/self2.s || fail=$((fail + 1))

if cmp -s bin/vgen_out/self1.s bin/vgen_out/self2.s; then
	printf 'PASS  %-10s vgen2 output is a fixed point\n' "selfhost"
	pass=$((pass + 1))
else
	printf 'FAIL  %-10s vgen2 output differs from vgen output\n' "selfhost"
	fail=$((fail + 1))
fi

as --64 -I vlib/compiler -o bin/vgen_out/self2.o bin/vgen_out/self2.s || fail=$((fail + 1))
ld -o bin/vgen_out/vgen3 bin/vgen_out/self2.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || fail=$((fail + 1))
./bin/vgen_out/vgen3 examples/basics/hello.v > bin/vgen_out/hello_self.s || fail=$((fail + 1))
as --64 -I vlib/compiler -o bin/vgen_out/hello_self.o bin/vgen_out/hello_self.s || fail=$((fail + 1))
ld -o bin/vgen_out/hello_self bin/vgen_out/hello_self.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o || fail=$((fail + 1))
want=$("./bin/v001" examples/basics/hello.v 2>&1)
got=$(bin/vgen_out/hello_self 2>&1)
if [ "$got" = "$want" ]; then
	printf 'PASS  %-10s third-stage vgen compiles hello\n' "stage3"
	pass=$((pass + 1))
else
	printf 'FAIL  %-10s third-stage output differs\n' "stage3"
	fail=$((fail + 1))
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
