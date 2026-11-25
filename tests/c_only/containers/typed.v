struct Box {
mut:
	n int
	tags []string
	index map[string]int
}

fn bump(n int) int {
	return n + 1
}

fn main() {
	mut b := Box{n: 1, tags: ['a', 'b'], index: {'x': 2}}
	b.n = bump(b.n)
	println(b.n)
	println(b.tags.len)
	println(b.tags[1])
	println(b.index['x'])

	mut m map[string]int
	m['z'] = 9
	println(m['z'])
	println(m['none'])
	println(m.len)

	mut xs []int
	println(xs.len)
	xs.push(7)
	println(xs[0])

	mut s := 'abc'
	for i, c in s {
		println(i)
		println(c)
	}
	for c in 'xy' {
		println(c)
	}
}
