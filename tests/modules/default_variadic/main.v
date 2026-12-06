module main

import pkg

fn main() {
	println(pkg.tag('one'))
	println(pkg.tag('one', ' | '))
	println(pkg.total(0))
	println(pkg.total(10, 1, 2))
	nums := [3, 4]
	println(pkg.total(0, nums...))
	mut s := pkg.Shelf{}
	s.stock()
	s.stock(4)
	println(s.count)
}