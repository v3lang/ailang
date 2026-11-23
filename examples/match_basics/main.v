enum Color {
	red
	green
	blue
}

fn label(c Color) string {
	return match c {
		Color.red { 'red' }
		Color.green { 'green' }
		Color.blue { 'blue' }
	}
}

fn main() {
	for n in [0, 2, 4, 9] {
		match n {
			0 { println('zero') }
			1...3 { println('small') }
			else { println('large') }
		}
	}
	println(label(Color.green))
	println(match 'x' {
		'a' { 1 }
		'x' { 2 }
		else { 3 }
	})
}
