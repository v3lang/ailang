module main
import math
import point

fn main() {
	println(math.add(2, 3))
	p := point.Point{ x: 1, y: 2 }
	println(p.sum())
}