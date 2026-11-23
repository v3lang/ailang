struct Point {
	x int
	y int
}

enum Color {
	red
	blue
}

const (
	A = 2
	B = A * 3
	S = 'V'
	FULL = S + 'lang'
	FLAG = B > 5
	ORIGIN = Point{}
	RED = Color.red
	COLORS = [Color.red, Color.blue]
	TAGS = ['a', 'b']
)

fn main() {
	println(B)
	println(FULL)
	println(FLAG)
	println(ORIGIN)
	println(RED)
	println(COLORS)
	println(TAGS)
	println(TAGS.len)
	println('${FULL}!')
}
