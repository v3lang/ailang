module main
import point

fn main() {
	mut p := point.Point{}
	p.x = 7
	println(p.sum())
}