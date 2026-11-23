struct P {
	a int
	b ?int
}

fn pick(x ?int) ?int {
	if x == 0 {
		return error('zero')
	}
	return x?
}

fn fallback(x int) ?int {
	if x < 0 {
		return error('neg')
	}
	return x
}

fn main() {
	p := P{a: 1, b: 2}
	println(p.b or { -1 })
	mut o ?int
	o = 3
	println(o or { -2 })
	println(pick(7) or { -5 })
	println(fallback(-1) or { -6 })
}
