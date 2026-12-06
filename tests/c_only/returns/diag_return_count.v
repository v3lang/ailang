module main

fn two() (int, int) {
	return 1
}

fn main() {
	a, b := two()
	println(a)
	println(b)
}