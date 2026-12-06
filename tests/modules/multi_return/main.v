module main

import pkg

fn main() {
	p, rest := pkg.split(7)
	println("$p.left $p.right $rest")
	name, ok := pkg.label()
	println("$name $ok")
}