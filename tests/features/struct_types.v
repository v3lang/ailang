struct T {
	a i8
	b i16
	c i32
	d i64
	e u8
	f u16
	g u32
	h u64
	i f32
	j f64
	k bool
}

fn main() {
	t := T{a: i8(-7), b: i16(7), c: i32(70), d: i64(700), e: u8(255), f: u16(65535), g: u32(4294967295), h: u64(42), i: f32(1.5), j: f64(2.5), k: true}
	println(t.a)
	println(t.b)
	println(t.c)
	println(t.d)
	println(t.e)
	println(t.f)
	println(t.g)
	println(t.h)
	println(t.i)
	println(t.j)
	println(t.k)
}
