#!/bin/sh
# Build the v001 interpreter with plain as/ld (no make required).
set -e
cd "$(dirname "$0")"
mkdir -p bin/obj
for m in data rt rt_linux lexer parser structs astdump eval main start_linux; do
	as --64 -I vlib/compiler -o "bin/obj/$m.o" "vlib/compiler/$m.s"
done
ld -o bin/v001 bin/obj/data.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/lexer.o bin/obj/parser.o bin/obj/structs.o bin/obj/astdump.o bin/obj/eval.o bin/obj/main.o bin/obj/start_linux.o
echo "built bin/v001"
