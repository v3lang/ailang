module main
import vmath
import point

fn main() {
	println(vmath.add(2, 3))
	p := point.Point{ x: 1, y: 2 }
	println(p.sum())
}