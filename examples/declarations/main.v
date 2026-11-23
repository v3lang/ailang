type Count = int

enum Color {
	red
	green = 5
	blue
}

struct Point {
	x int
	y int
}

const (
	BASE = 10
	NEXT = BASE + 1
	ORIGIN = Point{}
	RED = Color.red
	COLORS = [Color.red, Color.green]
)

fn main() {
	println(NEXT)
	println(ORIGIN)
	println(RED)
	println(COLORS)
	println(int(Color.blue))
	println(Color.green.str())
	mut n Count
	n = 3
	println(n)
}
