fn tag[T, U](a T, b U) string {
	$if T is int {
		$if U is string {
			return 'int+string'
		} $else {
			return 'int+other'
		}
	} $else {
		return 'not-int'
	}
}

fn both[T, U](a T, b U) string {
	mut out := ''
	$if T is string {
		out = out + 'T-string'
	} $else {
		out = out + 'T-other'
	}
	$if U is string {
		out = out + '/U-string'
	} $else {
		out = out + '/U-other'
	}
	return out
}

fn main() {
	println(tag(1, 'x'))
	println(tag(1, 2))
	println(tag('a', 'b'))
	println(both('a', 'b'))
	println(both('a', 1))
	println(both(1, 2))
}