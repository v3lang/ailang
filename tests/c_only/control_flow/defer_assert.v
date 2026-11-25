fn greet(name string) string {
	defer {
		println('cleanup ' + name)
	}
	defer { println('second') }
	println('body ' + name)
	return 'ret ' + name
}

fn counter() int {
	mut n := 1
	defer { n = 9 }
	return n
}

struct P {
mut:
	x int
}

fn (mut p P) bump() int {
	defer { p.x = p.x + 1 }
	return p.x
}

fn note() {
	defer { println('void defer') }
	println('void body')
}

fn main() {
	println(greet('v'))
	println(counter())
	note()
	mut q := P{x: 5}
	println(q.bump())
	println(q.x)
	assert 2 > 1
	assert true, 'never printed'
}
