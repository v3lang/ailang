fn join_all[T](items []T) string {
	mut out := ''
	for i, it in items {
		$if T is string {
			out = out + it
		} $else {
			if i > 0 {
				out = out + ','
			}
			out = out + '${it}'
		}
	}
	return out
}

fn probe[T](x T) string {
	if true {
		$if T is int {
			return 'nested-int'
		}
	}
	return 'nested-other'
}

fn main() {
	println(join_all(['a', 'b', 'c']))
	println(join_all([4, 5]))
	println(probe(1))
	println(probe('x'))
}