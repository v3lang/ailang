module main

fn max_of[T](a T, b T) T {
	if a > b {
		return a
	}
	return b
}

fn main() {
	println(max_of(1, 'two'))
}