struct Point {
	x int
	y int
}

fn (p Point) sum() int {
	return p.x + p.y
}

fn (p Point) plus(n int) Point {
	return Point{x: p.x + n, y: p.y + n}
}

fn main() {
	p := Point{x: 1, y: 2}
	println(p.missing())
}
