module main

fn max_of[T](a T, b T) T {
	if a > b {
		return a
	}
	return b
}

fn repeat[T](value T, n int) []T {
	mut out := []T{}
	mut i := 0
	for i < n {
		out << value
		i = i + 1
	}
	return out
}

fn max_of_all[T](a T, b T, c T) T {
	first := max_of[T](a, b)
	return max_of(first, c)
}

fn label_max[T](a T, b T) string {
	return 'max=${max_of(a, b)}'
}

fn main() {
	println(max_of(2, 9))
	println(max_of_all(4, 8, 6))
	println(label_max(5, 12))
	println(repeat('x', 3))
	println(repeat(2, 2))
}