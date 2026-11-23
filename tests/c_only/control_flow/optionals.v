fn positive(n int) ?int {
	if n <= 0 {
		return error('not positive')
	}
	return n * 2
}

fn positive_chain(n int) ?int {
	x := positive(n)?
	return x + 1
}

fn positive_bang(n int) !int {
	if n <= 0 {
		return error('not positive bang')
	}
	return n + 3
}

fn bang_chain(n int) !int {
	x := positive_bang(n)!
	return x + 1
}

fn main() {
	println(positive(3) or { -1 })
	println(positive(-3) or { -1 })
	println(positive_chain(3) or { -1 })
	println(positive_chain(-3) or { -1 })
	println(positive_bang(2) or { -2 })
	println(positive_bang(-2) or { -2 })
	println(bang_chain(2) or { -3 })
	println(bang_chain(-2) or { -3 })
}
