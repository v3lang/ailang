struct Point {
mut:
	x int
	y int
}

struct Counter {
mut:
	n int
}

fn (p Point) sum() int {
	return p.x + p.y
}

fn (p Point) plus(n int) int {
	return p.x + p.y + n
}

fn (p Point) scaled(k int) Point {
	return Point{x: p.x * k, y: p.y * k}
}

fn (c &Counter) value() int {
	return c.n
}

fn (c &Counter) bump(step int) {
	c.n = c.n + step
}

fn main() {
	mut p := Point{x: 1, y: 2}
	sum := p.sum
	plus := p.plus
	scaled := p.scaled
	println(sum())
	println(plus(10))
	println(scaled(3).y)

	p.x = 10
	println(sum())
	println(p.sum())
	println(str(sum))

	mut c := Counter{n: 5}
	read := c.value
	println(read())
	bump := c.bump
	bump(2)
	println(c.n)
	println(read())
}
