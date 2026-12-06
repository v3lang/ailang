struct Box[T] {
	val T
}

fn (b Box[T]) kind() string {
	$if T is int {
		return 'box-int'
	} $else $if T is string {
		return 'box-string'
	} $else {
		return 'box-other'
	}
}

fn (b Box[T]) doubled() string {
	$if T is int {
		return '${b.val * 2}'
	}
	return '${b.val}'
}

fn main() {
	println(Box[int]{ val: 2 }.kind())
	println(Box[string]{ val: 'a' }.kind())
	println(Box[bool]{ val: true }.kind())
	println(Box[int]{ val: 21 }.doubled())
	println(Box[string]{ val: 'a' }.doubled())
}