struct Point {
	x int
	y int
}

fn (p Point) scaled(k int) Point {
	return Point{x: p.x * k, y: p.y * k}
}

fn main() {
	p := Point{x: 1, y: 2}
	p.scaled(3).x = 9
	println(p.x)
}
