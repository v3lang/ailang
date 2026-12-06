struct Tag {
	n int
}

fn pick[T](x T) string {
	$if T is bool {
		return 'bool'
	} $else $if T is Tag {
		return 'tag'
	}
	return 'fallthrough'
}

fn main() {
	println(pick(true))
	println(pick(Tag{ n: 1 }))
	println(pick('text'))
	println(pick[int](9))
}