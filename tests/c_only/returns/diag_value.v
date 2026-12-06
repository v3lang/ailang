module main

fn two() (int, int) {
	return 1, 2
}

fn main() {
	f := two
	println(f)
}