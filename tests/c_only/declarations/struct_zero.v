struct Inner {
mut:
	n int
}

struct Outer {
mut:
	i Inner
	b bool
	s string
}

fn main() {
	o := Outer{}
	println(o.i.n)
	println(o.b)
	println(o.s.len)
	mut p := Outer{}
	p.i.n = 5
	println(p.i.n)
}
