fn parse(n int) ?int {
	if n < 0 {
		return error('neg')
	}
	return n
}

fn twice(n int) ?int {
	x := parse(n) or { return error('skip') }
	return x * 2
}

fn main() {
	println(twice(4) or { -1 })
	println(twice(-4) or { -2 })
}
