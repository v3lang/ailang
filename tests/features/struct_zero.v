struct Inner {
	s string
	n i8
}

struct P {
	a i8
	b bool
	s string
	f f64
	i32v i32
	inner Inner
}

fn main() {
	p := P{a: i8(1)}
	println(p.a)
	println(p.b)
	println(p.s.len)
	println(p.s == '')
	println(p.f)
	println(p.i32v)
	println(p.inner.s.len)
	println(p.inner.s == '')
	println(p.inner.n)
	q := P{a: i8(2), b: true, s: 'x', f: f64(1.5), i32v: i32(7), inner: Inner{s: 'y', n: i8(9)}}
	println(q.a)
	println(q.b)
	println(q.s)
	println(q.f)
	println(q.i32v)
	println(q.inner.s)
	println(q.inner.n)
}
