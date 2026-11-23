enum Color {
	red
	green
	blue
}

fn color_name(c Color) string {
	return match c {
		Color.red { 'red' }
		Color.green { 'green' }
		Color.blue { 'blue' }
	}
}

fn classify(n int) string {
	mut out := ''
	match n {
		0 {
			out = 'zero'
		}
		1, 2 {
			out = 'small'
		}
		3...5 {
			out = 'middle'
		}
		else {
			out = 'other'
		}
	}
	return out
}

fn main() {
	for n in [0, 1, 2, 3, 5, 7] {
		println(classify(n))
	}
	for c in [Color.red, Color.green, Color.blue] {
		println(color_name(c))
	}
	flag := true
	match flag {
		true { println('yes') }
		false { println('no') }
	}
	println(match 'v' {
		'a' { 1 }
		'v' { 2 }
		else { 3 }
	})
	mut total := 0
	for n in [1, 2, 3, 9] {
		match n {
			1...2 { total = total + n }
			3 { total = total + 10 }
			else { total = total + 100 }
		}
	}
	println(total)
	match 4 {
		4 {
			match 5 {
				5 { println('nested') }
				else { println('bad') }
			}
		}
		else { println('bad') }
	}
}
