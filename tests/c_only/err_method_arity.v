struct Point {
	x int
	y int
}

fn (p Point) sum() int {
	return p.x + p.y
}

fn main() {
	p := Point{x: 1, y: 2}
	println(p.sum(1))
}
