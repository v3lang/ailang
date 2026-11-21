#!/bin/sh
# Cross-build the Windows interpreter (PE) with GNU binutils only.
#   as (ELF objects) -> ld -m i386pep (PE) -> pewrap.py (KERNEL32 imports)
set -e
cd "$(dirname "$0")"
mkdir -p bin/obj
for m in data rt rt_win lexer parser structs astdump eval main start_win; do
	as --64 -I vlib/compiler -o "bin/obj/w_$m.o" "vlib/compiler/$m.s"
done
ld -m i386pep -e _start --subsystem console --stack 8388608 \
	-o bin/v001.raw.exe \
	bin/obj/w_data.o bin/obj/w_rt.o bin/obj/w_rt_win.o bin/obj/w_lexer.o \
	bin/obj/w_parser.o bin/obj/w_structs.o bin/obj/w_astdump.o bin/obj/w_eval.o bin/obj/w_main.o bin/obj/w_start_win.o
python3 vlib/compiler/pewrap.py bin/v001.raw.exe bin/v001.exe
rm -f bin/v001.raw.exe
echo "built bin/v001.exe"
