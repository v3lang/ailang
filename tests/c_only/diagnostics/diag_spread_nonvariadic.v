fn f(a int, b int) int {
	return a + b
}

fn main() {
	xs := [1, 2]
	println(f(xs...))
}
