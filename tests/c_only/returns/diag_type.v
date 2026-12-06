module main

fn two() (int, int) {
	return "x", 2
}

fn main() {
	a, b := two()
	println(a)
	println(b)
}