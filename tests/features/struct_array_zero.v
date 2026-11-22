struct Inner {
	arr []int
	tag string
}

struct Box {
	a i8
	inner Inner
	arr []int
	s string
}

fn main() {
	b := Box{a: i8(1)}
	println(b.arr.len)
	println(b.s == '')
	println(b.inner.arr.len)
	println(b.inner.tag == '')
	println(b.a)
	c := Box{a: i8(2), inner: Inner{arr: [8, 9], tag: 'z'}, arr: [4, 5], s: 'x'}
	println(c.arr.len)
	println(c.arr[0])
	println(c.arr[1])
	println(c.s)
	println(c.inner.arr.len)
	println(c.inner.arr[0])
	println(c.inner.tag)
	println(c.a)
}
