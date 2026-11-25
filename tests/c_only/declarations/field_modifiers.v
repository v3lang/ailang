struct S {
	id int
mut:
	name string
pub:
	code int
pub mut:
	age int
}

struct T {
mut n int
pub tag string
pub mut score int
}

fn main() {
	mut s := S{id: 1, name: 'a', code: 2, age: 3}
	s.name = 'b'
	s.age = 4
	println(s.id)
	println(s.name)
	println(s.code)
	println(s.age)

	mut t := T{n: 5, tag: 'x', score: 6}
	t.n = 7
	t.score = 8
	println(t.n)
	println(t.tag)
	println(t.score)
}
