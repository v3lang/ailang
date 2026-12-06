module main

fn two() (int, int) {
	return 1, 2
}

fn main() {
	a := 0
	mut b := 0
	a, b = two()
	println(a)
	println(b)
}