struct Point {
mut:
	x int
	y int
}

struct Box {
mut:
	p Point
}

fn (p Point) sum() int {
	return p.x + p.y
}

fn (p Point) scaled(k int) Point {
	return Point{x: p.x * k, y: p.y * k}
}

fn (p Point) plus(n int) Point {
	return Point{x: p.x + n, y: p.y + n}
}

fn (p Point) doubled() int {
	return p.sum() * 2
}

fn (p Point) show() {
	println(p.x)
	println(p.y)
}

fn bump(n int) int {
	return n + 1
}

fn (p Point) bumped() int {
	return bump(p.x)
}

fn total(p Point) int {
	return p.sum()
}

fn (mut p Point) shift(dx int, dy int) {
	p.x = p.x + dx
	p.y = p.y + dy
}

fn main() {
	p := Point{x: 1, y: 2}
	println(p.sum())
	println(p.doubled())
	println(p.scaled(3).x)
	println(p.plus(4).sum())
	p.show()
	println(p.bumped())
	println(total(p))

	mut m := Point{x: 5, y: 6}
	m.shift(10, 20)
	println(m.sum())

	b := Box{p: Point{x: 2, y: 3}}
	println(b.p.sum())
	println(b.p.scaled(2).sum())

	mut g := Box{p: Point{x: 0, y: 0}}
	g.p.shift(7, 8)
	println(g.p.sum())

	mut xs := [Point{x: 1, y: 1}, Point{x: 2, y: 2}]
	println(xs[0].sum())
	println(xs[1].scaled(5).sum())

	mut points := {'a': Point{x: 3, y: 3}}
	println(points['a'].sum())
}
