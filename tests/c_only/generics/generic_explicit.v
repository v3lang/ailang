module main

fn max_of[T](a T, b T) T {
	if a > b {
		return a
	}
	return b
}

fn first_or[T](items []T, fallback T) T {
	if items.len == 0 {
		return fallback
	}
	return items[0]
}

fn twice_angle[T](value T) []T {
	mut out := []T{}
	out << value
	out << value
	return out
}

fn main() {
	println(max_of[int](10, 2))
	println(max_of[string]('a', 'z'))
	println(max_of<int>(1, 5))
	println(first_or[int]([]int{}, 4))
	println(twice_angle[int](3))
}