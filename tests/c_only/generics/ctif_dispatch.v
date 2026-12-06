struct Rect {
	w int
}

fn describe[T](x T) string {
	$if T is int {
		return 'int'
	} $else $if T is string {
		return 'string'
	} $else $if T is []int {
		return 'list'
	} $else $if T is Rect {
		return 'rect'
	} $else {
		return 'other'
	}
}

fn main() {
	println(describe(1))
	println(describe('hi'))
	println(describe([1, 2]))
	println(describe(Rect{ w: 3 }))
	println(describe(1.5))
}