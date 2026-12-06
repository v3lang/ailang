module main

fn two() (int, int) {
	return 1, 2
}

fn main() {
	a, b, c := two()
	println(a)
}