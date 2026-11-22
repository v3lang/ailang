struct Point {
	x int
	y int
}

fn (mut p Point) shift(dx int) {
	p.x = p.x + dx
}

fn main() {
	p := Point{x: 1, y: 2}
	p.shift(3)
	println(p.x)
}
