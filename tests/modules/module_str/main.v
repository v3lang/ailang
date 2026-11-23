module main
import point

fn main() {
	p := point.Point{ x: 3, y: 4 }
	println(p)
	println([p, point.Point{ x: 5, y: 6 }])
}