struct P {
	x ?int
}

fn get(p P) int {
	return p.x
}

fn main() {
	println(get(P{}))
}
