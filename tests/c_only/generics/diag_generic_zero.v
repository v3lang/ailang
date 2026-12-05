module main

fn collect[T](a T, b T) []T {
	mut out T
	out = a
	return [out, b]
}

fn main() {
	println(collect(1, 2))
}