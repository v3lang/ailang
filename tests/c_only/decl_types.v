type Count = int
type P = Point
type Nums = []int
type Bag = map[string]int

enum Color {
	red
	green
}

struct Point {
	x int
	y int
}

struct Wrap {
	p P
	n Count
	b Bag
	c Color
}

fn (p P) sum() int {
	return p.x + p.y
}

fn make_count() Count {
	return 4
}

fn main() {
	p := P{x: 1, y: 2}
	println(p.sum())
	w := Wrap{}
	println(w)
	mut n Nums
	n << 1
	println(n)
	println(make_count())
	mut b Bag
	b['x'] = 1
	println(b)
}
