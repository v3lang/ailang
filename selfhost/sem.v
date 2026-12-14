// selfhost/sem.v -- 语义检查 CLI，基于 selfhost/vsem。
//
//   sem.exe <file.v>
//
// 与 Python 侧口径一致：有诊断时打印 `<file>: vc: error: sem: ...` 并以 2 退出；
// 覆盖不到的构造打印 `sem: unsupported ...` 并以 4 退出（由差分驱动单列统计）。
// 位置信息尚未进差分：vparse 的 AST 不带 span，见 selfhost/README.md。
module main

import os
import vlex
import vparse
import vsem

fn main() {
	args := os.args()
	if args.len < 2 {
		eprintln('usage: sem.exe <file.v>')
		exit(2)
	}
	src := os.read_file(args[1])
	if src.len == 0 {
		eprintln('sem: cannot read ' + args[1])
		exit(5)
	}
	toks := vlex.tokenize(src)
	mut p := vparse.new_parser(toks)
	p.parse_program()
	if p.bad {
		eprintln('sem: parse error: ' + p.errtxt)
		exit(3)
	}
	msg, unsup, dpos := vsem.check(vparse.dump_program(p), args[1])
	if unsup != '' {
		eprintln('sem: unsupported ' + unsup)
		exit(4)
	}
	if msg != '' {
		eprintln(vsem.diag_line(src, args[1], msg, dpos))
		exit(2)
	}
}
