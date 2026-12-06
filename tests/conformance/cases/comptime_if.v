struct Point {
	x int
}

struct Cell[T] {
	value T
}

fn (c Cell[T]) describe() string {
	$if T is bool {
		return 'cell-bool'
	} $else {
		return 'cell-other'
	}
}

fn tag[T](value T) string {
	$if T is int {
		return 'int'
	} $else $if T is string {
		return 'string'
	} $else $if T is []int {
		return 'list'
	} $else $if T is Point {
		return 'point'
	} $else {
		return 'other'
	}
}

fn twice[T](value T) T {
	$if T is int {
		return value * 2
	}
	return value
}

fn main() {
	println(tag(1))
	println(tag('a'))
	println(tag([1, 2]))
	println(tag(Point{ x: 1 }))
	println(tag(1.5))
	println(Cell[int]{ value: 1 }.describe())
	println(Cell[bool]{ value: true }.describe())
	println(twice(21))
	println(twice('x'))
}