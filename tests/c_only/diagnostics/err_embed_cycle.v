struct A {
	B
}

struct B {
	A
}

fn main() {
	println('unreachable')
}
