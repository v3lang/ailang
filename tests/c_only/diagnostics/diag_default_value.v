fn take(cb fn (int, int) int) int {
	return cb(1, 2)
}

fn f(a int, b int = 2) int {
	return a + b
}

fn main() {
	println(take(f))
}