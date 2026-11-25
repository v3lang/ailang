struct T {
mut:
	n int
}

struct S {
	&T
}

fn main() {
	println('unreachable')
}
