module main

fn pair[T](a T, b T) (T, T) {
	return a, b
}

fn main() {
	x, y := pair[int](1, 2)
	println(x)
	println(y)
}