import shapes

fn main() {
	p := shapes.pair(3, 4)
	println(p.a)
	println(p.first())
	mut q := shapes.Pair[string]{a: "k", b: "v"}
	q.swap()
	println(q.a)
	println(q.b)
	mut s := shapes.Stack[int]{items: []int{}}
	s.push(7)
	s.push(8)
	println(s.size())
	println(s.items[1])
	r := shapes.Pair[f64]{a: 1.5, b: 2.5}
	println(r.first())
}
