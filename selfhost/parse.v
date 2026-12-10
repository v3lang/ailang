// selfhost/parse.v -- AST dump CLI on top of the vparse module.
//
//   parse.exe <file.v>
//
// Prints the canonical tree of tests/dump_ast.py.  Positions are not part of
// it: the Python front end keys spans by `id(node)`, which a from-scratch
// parser cannot reproduce, so the F2 differential compares shape only.
module main

import os
import vlex
import vparse

fn main() {
	args := os.args()
	if args.len < 2 {
		eprintln('usage: parse.exe <file.v>')
		exit(2)
	}
	src := os.read_file(args[1])
	toks := vlex.tokenize(src)
	mut p := vparse.new_parser(toks)
	p.parse_program()
	if p.bad {
		eprintln('parse: ' + p.errtxt)
		exit(3)
	}
	tree := vparse.dump_program(p)
	println(vparse.emit_node(tree, 0))
}
