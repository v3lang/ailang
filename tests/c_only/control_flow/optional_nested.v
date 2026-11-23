fn inner(n int) ?int {
	if n <= 0 {
		return error('inner')
	}
	return n
}

fn outer(n int) ?int {
	if n == 0 {
		x := inner(n) or { return error('zero') }
		return x
	}
	return inner(n)?
}

fn main() {
	println(outer(5) or { -1 })
	println(outer(0) or { -2 })
}
