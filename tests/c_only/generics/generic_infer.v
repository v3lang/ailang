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

fn twice[T](value T) []T {
	mut out := []T{}
	out << value
	out << value
	return out
}

fn main() {
	println(max_of(3, 7))
	println(max_of(7, 3))
	println(max_of('abc', 'abd'))
	println(max_of(1.5, 2.5))
	println(first_or([4, 5, 6], 0))
	println(first_or([]string{}, 'none'))
	println(first_or([]int{}, 9))
	println(twice(2))
	println(twice('ab'))
}