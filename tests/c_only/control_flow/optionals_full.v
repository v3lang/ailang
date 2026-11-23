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

fn early(x int) ?int {
	y := fallback(x) or { return error('skip') }
	return y + 1
}

fn main() {
	p := P{a: 1, b: 2}
	println(p.b or { -1 })
	mut o ?int
	o = 3
	println(o or { -2 })
	arr := []?int{4, 5}
	println(arr[0] or { -3 })
	m := map[string]?int{'k': 6}
	println(m['k'] or { -4 })
	r := fallback(-1) or {
		println(err)
		0
	}
	println(r)
	println(pick(7) or { -5 })
	println(early(2) or { -6 })
}