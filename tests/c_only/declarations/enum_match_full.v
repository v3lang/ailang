enum Color {
	red
	green
	blue
}

fn name(c Color) string {
	match c {
		Color.red {
			return 'warm'
		}
		Color.green {
			return 'cool'
		}
		Color.blue {
			return 'cold'
		}
		else {
			return 'unknown'
		}
	}
}

fn main() {
	println(name(Color.red))
	println(name(Color.green))
	println(name(Color.blue))
	println(int(Color.blue))
}
