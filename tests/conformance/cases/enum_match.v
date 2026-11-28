enum Color {
	red
	green
	blue
}

const limit = 3

fn temperature(c Color) string {
	if c == Color.red {
		return 'warm'
	}
	return 'cool'
}

fn main() {
	println(limit)
	println(temperature(Color.red))
	println(temperature(Color.green))
}