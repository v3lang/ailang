struct Empty {}

struct Person {
	name string
	age  int
}

struct Plain {
	name string
	age  int
	tags []string
}

struct Wrap {
	p Person
}

struct Temp {
	n  int
	s  string
	xs []int
}

struct Seed {
	n int
}

struct Marker {
	value int
}

fn (p Person) str() string {
	return 'P:' + p.name
}

fn (s Seed) new() Seed {
	return Seed{n: s.n + 1}
}

fn (mut m Marker) del() {
	m.value = -1
}

fn main() {
	p := Person{name: 'Ann', age: 3}
	println(p.str())
	println(p)
	println('x=' + p)
	println(p + '!')

	w := Wrap{p: p}
	println(w.str())
	println(w)
	println(str(w))
	println(string(w))

	q := Plain.new()
	println(q.str())
	println('x=' + p + q)

	println(Empty.new().str())
	println(Empty.new())
	println(p.new().str())

	mut t := Temp{n: 5, s: 'hi', xs: [1, 2]}
	println(t.str())
	t.del()
	println(t.str())
	println(t.n)
	println(t.s == '')
	println(t.xs.len)

	s := Seed{n: 4}
	println(s.new().n)
	println(Seed.new().n)

	mut mk := Marker{value: 7}
	mk.del()
	println(mk.value)
}
