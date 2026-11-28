struct Point {
mut:
	x int
	y int
}

fn main() {
	mut p := Point{x: 1, y: 2}
	println(p.x)
	p.x = 7
	println(p.x + p.y)
	q := Point{x: 2, y: 3}
	println(q.x)
}