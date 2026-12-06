fn f(x int) int {
	$if T is int {
		return 1
	}
	return x
}

fn main() {
	println(f(1))
}