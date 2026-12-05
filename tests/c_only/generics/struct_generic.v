module main

struct Pair[T] {
mut:
	a T
	b T
}

struct Box[T] {
mut:
	inner Pair[T]
	items []T
}

fn main() {
	p := Pair[int]{a: 1, b: 2}
	println(p.a)
	println(p.b)
	q := Pair[string]{a: 'x', b: 'y'}
	println(q.b)
	bx := Box[int]{inner: Pair[int]{a: 3, b: 4}, items: [5, 6]}
	println(bx.inner.a)
	println(bx.inner.b)
	println(bx.items[1])
	n := Box[Pair[string]]{items: [Pair[string]{a: 'p', b: 'q'}]}
	println(n.items[0].a)
	println(n.items[0].b)
	mut blank := Pair[int]{}
	println(blank.a)
	println(blank.b)
	pos := Pair[int]{7, 8}
	println(pos.b)
	mut arr := []Pair[int]{}
	arr << Pair[int]{a: 9, b: 10}
	println(arr[0].a)
	mut m := map[string]Pair[int]{}
	m['k'] = Pair[int]{a: 11, b: 12}
	println(m['k'].b)
}
