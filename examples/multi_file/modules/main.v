module main
import greet
import shapes

fn main() {
	println(greet.hello("V"))
	s := shapes.Rect{ w: 3, h: 4 }
	println(s.area())
}