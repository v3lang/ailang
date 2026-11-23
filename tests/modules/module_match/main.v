import math5

fn main() {
	c := math5.Color.green
	println(math5.label(c))
	match c {
		math5.Color.red { println('r') }
		math5.Color.green { println('g') }
		math5.Color.blue { println('b') }
	}
	println(match c {
		math5.Color.red { 1 }
		math5.Color.green { 2 }
		math5.Color.blue { 3 }
	})
}
