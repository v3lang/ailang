module main

struct Pair[T] {
mut:
	a T
	b T
}

fn main() {
	p := Pair[int, string]{a: 1, b: 'x'}
	println(p.a)
}
