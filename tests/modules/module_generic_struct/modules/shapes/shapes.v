module shapes

pub struct Pair[T] {
pub mut:
	a T
	b T
}

pub fn (p Pair[T]) first() T {
	return p.a
}

pub fn (mut p Pair[T]) swap() {
	tmp := p.a
	p.a = p.b
	p.b = tmp
}

pub fn pair[T](a T, b T) Pair[T] {
	return Pair[T]{a: a, b: b}
}

pub struct Stack[T] {
pub mut:
	items []T
}

pub fn (mut s Stack[T]) push(v T) {
	s.items << v
}

pub fn (s Stack[T]) size() int {
	return s.items.len
}
