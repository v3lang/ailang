fn maybe(n int) ?int {
	if n < 0 {
		return none
	}
	return n
}

fn main() {
	a := maybe(4)
	if a != none {
		println(a + 1)
	} else {
		println(0)
	}

	b := maybe(-1)
	if b != none {
		println(b - 1)
	} else {
		println(-1)
	}

	if a == none {
		println(-2)
	} else {
		println(a * 2)
	}

	// Outside the narrowed branch the optional type is restored.
	println(a or { -3 })
	println(b or { -4 })
}
