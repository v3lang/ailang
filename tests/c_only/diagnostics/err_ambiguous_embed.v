struct A {
	name string
}

struct B {
	name string
}

struct C {
	A
	B
}

fn main() {
	c := C{}
	println(c.name)
}
