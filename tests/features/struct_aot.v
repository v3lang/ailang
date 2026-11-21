struct In {
	a int
	b bool
}
struct Out {
	x bool
	i In
	y int
}
fn main() {
	mut n := In{a: 7, b: false}
	mut o := Out{x: true, i: n, y: 9}
	println(o.x)
	println(o.i.a)
	println(o.i.b)
	println(o.y)
	o.i.a = 42
	o.y = 11
	println(o.i.a)
	println(o.y)
}
