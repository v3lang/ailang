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

fn main() {
	println(max_of(3, 7))
	println(max_of('abc', 'abd'))
	println(max_of[int](10, 2))
	nums := [4, 5, 6]
	println(first_or(nums, 0))
	println(first_or([]string{}, 'none'))
	println(first_or[int]([]int{}, 9))
}