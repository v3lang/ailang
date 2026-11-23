#!/bin/bash
# 里程碑 2 验收：用 V 写的词法器 examples/compiler/vlex.v 与汇编版 --tokens 逐字节比对。
set -u
cd "$(dirname "$0")/.." || exit 1
fail=0
count=0
for f in $(find examples/basics examples/features examples/compiler tests/language -name '*.v' ! -path 'examples/features/declarations.v' | sort); do
	[ -f "$f" ] || continue
	count=$((count + 1))
	./bin/v001 examples/compiler/vlex.v "$f" 2>/dev/null | grep '^tok ' > /tmp/v001_vlex_tokens.txt
	./bin/v001 "$f" --tokens 2>/dev/null | grep '^tok ' > /tmp/v001_asm_tokens.txt
	if ! cmp -s /tmp/v001_vlex_tokens.txt /tmp/v001_asm_tokens.txt; then
		echo "FAIL  tokens $f"
		diff /tmp/v001_vlex_tokens.txt /tmp/v001_asm_tokens.txt | head -5
		fail=$((fail + 1))
	else
		echo "PASS  tokens $f"
	fi
done
if [ "$fail" -eq 0 ]; then
	echo "$count passed, 0 failed (V lexer == ASM lexer)"
else
	echo "$fail of $count failed"
fi
exit "$fail"
