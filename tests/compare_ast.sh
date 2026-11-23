#!/bin/bash
# 里程碑 3 验收：V 写的语法器 examples/compiler/vparse.v 与汇编版 --ast 逐字节比对。
# 只比较能成功解析的文件（汇编版 --ast 有输出）。
set -u
cd "$(dirname "$0")/.." || exit 1
fail=0
count=0
for f in $(find examples/basics examples/features examples/compiler tests/language -name '*.v' ! -path 'examples/features/declarations.v' | sort); do
	[ -f "$f" ] || continue
	./bin/v001 "$f" --ast 2>/dev/null | grep '^ast ' > /tmp/v001_asm_ast.txt
	[ -s /tmp/v001_asm_ast.txt ] || continue
	count=$((count + 1))
	./bin/v001 examples/compiler/vparse.v "$f" 2>/dev/null > /tmp/v001_v_ast.txt
	if ! cmp -s /tmp/v001_v_ast.txt /tmp/v001_asm_ast.txt; then
		echo "FAIL  ast $f"
		diff /tmp/v001_v_ast.txt /tmp/v001_asm_ast.txt | head -5
		fail=$((fail + 1))
	else
		echo "PASS  ast $f"
	fi
done
if [ "$fail" -eq 0 ]; then
	echo "$count passed, 0 failed (V parser == ASM AST)"
else
	echo "$fail of $count failed"
fi
exit "$fail"
