module main

fn two() (int, int) {
	return 1, 2
}

fn main() {
	x := two()
	println(x)
}