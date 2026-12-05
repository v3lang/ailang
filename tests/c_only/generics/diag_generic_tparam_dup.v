module main

fn dup[T, T](value T) T {
	return value
}

fn main() {
	println(dup(1))
}