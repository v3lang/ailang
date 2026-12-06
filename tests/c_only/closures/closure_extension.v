// Superset extensions of this subset: an implicit capture list (V requires
// `fn [base]`), and a `fn` typed variable declared without an initializer.
module main

fn twice(x int) int {
	return x * 2
}

fn main() {
	base := 7
	add := fn (x int) int {
		return base + x
	}
	println(add(1))

	mut handler fn (int) int
	println(handler)
	handler = twice
	println(handler(4))
}