module main

struct Point {
	x int
	y int
}

fn (p Point) split() (int, int) {
	return p.x, p.y
}

fn main() {
	p := Point{ x: 1, y: 2 }
	a, b := p.split()
	println(a)
	println(b)
}