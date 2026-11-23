struct P {
	x int
}

fn sum() int {
	return 99
}

fn (p P) sum() int {
	return p.x + 1
}

fn helper() int {
	return sum()
}

fn main() {
	p := P{x: 1}
	f := p.sum
	println(f())
	println(helper())
	if true {
		f := 7
		println(f)
	}
	println(f())
}
