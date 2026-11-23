module main
import util

fn main() {
	c := util.Counter{ n: 5 }
	println(c.bump().value())
}