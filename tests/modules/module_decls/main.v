module main
import math2

fn twice(n math2.Count) int {
	return n * 2
}

fn main() {
	println(math2.BASE)
	c := math2.Color.red
	println(c)
	println(math2.Color.green.str())
	b := math2.Box{}
	println(b)
	println(math2.total())
	println(twice(3))
}
