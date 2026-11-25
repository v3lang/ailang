struct P {
	x int
}

fn main() {
	a := P{x: 1}
	b := P{x: 1}
	println(a == b)
}
