module main

struct Pair[T] {
mut:
	a T
	b T
}

fn main() {
	p := Pair[int]{a: 1, b: 'x'}
	println(p.a)
}
