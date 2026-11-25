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
mut:
	value int
}

struct Group {
mut:
	title  string
	people []Person
	lookup map[string]Person
}

struct Label {
	text string
}

struct Loop {
	n int
}

struct Name {
	text string
}

fn (p Person) str() string {
	return 'P:' + p.name
}

fn (l Loop) str() string {
	return l
}

fn (n Name) str() string {
	return n.text
}

fn prefix(s string) string {
	return 'F:' + s
}

fn raw(p Person) string {
	return p
}

fn auto_raw(q Plain) string {
	return q
}

fn (l Label) with(s string) string {
	return l.text + s
}

fn (l Label) first() string {
	return Person{name: 'M', age: 0}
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

	ps := [p, Person{name: 'Bob', age: 4}, q]
	println(ps)
	println(str(ps))
	println('list=' + ps)

	people := {'a': p}
	println(people)
	println(str(people))

	others := {'q': q}
	println(others)
	println(str(others))
	println([Empty.new()])

	g := Group{title: 'T', people: ps, lookup: people}
	println(g)
	println(str(g))

	println(prefix(p))
	println(prefix(q))
	println(raw(p))
	println(auto_raw(q))
	println(Label{text: 'L'}.with(p))
	println(Label{text: 'L'}.first())

	mut text := ''
	text = p
	println(text)
	text = q
	println(text)

	mut g2 := Group{title: '', people: ps, lookup: people}
	g2.title = q
	println(g2.title)
	g2.lookup[q] = p
	println(g2.lookup[q])

	mut names := ['x', 'y']
	names[0] = p
	println(names)
	mut by := {'a': 'x'}
	by['a'] = q
	println(by)

	g3 := Group{title: p, people: [], lookup: people}
	println(g3.title)
	println(Loop{n: 9})

	mut keyed := {'x': 'v'}
	keyed[p] = 'ann'
	println(keyed[p])
	println(p in keyed)
	keyed[q] = 'plain'
	println(keyed[q])
	println(q in keyed)

	mut more := ['z']
	more.push(p)
	more.push(q)
	println(more)

	mixed := {'b': q, 'a': p}
	println(mixed)
	println(str(mixed))

	write_file(Name{text: 'auto_methods.path'}, 'path')
	println(read_file(Name{text: 'auto_methods.path'}))
	write_file('auto_methods.tmp', p)
	append_file('auto_methods.tmp', q)
	println(read_file('auto_methods.tmp'))
}
