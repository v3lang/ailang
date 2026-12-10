module shapes

pub fn max_of<T>(a T, b T) T {
	if a > b {
		return a
	}
	return b
}

pub fn first_or<T>(items []T, fallback T) T {
	if items.len == 0 {
		return fallback
	}
	return items[0]
}

pub fn repeat<T>(value T, n int) []T {
	mut out := []T{}
	mut i := 0
	for i < n {
		out << value
		i = i + 1
	}
	return out
}