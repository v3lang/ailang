module main
import shapes

fn main() {
	s := shapes.Square{ side: 4 }
	area := s.area
	println(area())
	scaled := s.scaled
	println(scaled(3).area())
	println(str(area))
}
