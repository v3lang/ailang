module main
import shapes

fn main() {
	s := shapes.Square{ side: 4 }
	println(s.area())
	println(s.scaled(2).area())
}