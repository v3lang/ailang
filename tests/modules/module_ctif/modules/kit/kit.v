module kit

pub struct Point {
	x int
}

pub fn mk_point(x int) Point {
	return Point{ x: x }
}

pub fn label[T](value T) string {
	$if T is int {
		return 'int'
	} $else $if T is Point {
		return 'point'
	} $else $if T is []int {
		return 'ints'
	} $else {
		return 'other'
	}
}

pub fn first_or[T](items []T, fallback T) T {
	$if T is string {
		if items.len > 0 {
			return items[0]
		}
		return fallback + '!'
	}
	if items.len > 0 {
		return items[0]
	}
	return fallback
}