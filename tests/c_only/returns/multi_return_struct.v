module main

struct Point {
	x int
	y int
}

fn make(x int, y int) (Point, int) {
	return Point{ x: x, y: y }, x + y
}

fn pick() (int, string) {
	defer println("done")
	return 7, "seven"
}

fn main() {
	p, sum := make(2, 5)
	println("$p.x $p.y $sum")
	println(p)

	n, s := pick()
	println("$n $s")
}