struct Pair[T] {
mut:
	a T
	b T
}

fn (p Pair[T]) first() T {
	return p.a
}

fn main() {
	p := Pair[int]{a: 3, b: 4}
	println(p.first())
	println(p.b)
	q := Pair[string]{a: 'ab', b: 'cd'}
	println(q.first())
	println(q.b)
}