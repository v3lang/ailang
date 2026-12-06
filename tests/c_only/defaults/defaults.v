module main

const greeting_default = 'hello'
const base = 2

fn greet(name string, greeting string = greeting_default, times int = 1) string {
	mut out := greeting + ', ' + name + '!'
	if times > 1 {
		out = out + ' ' + greeting + ', ' + name + '!'
	}
	return out
}

fn scale(n int, factor int = base * 2, offset int = 1) int {
	return n * factor + offset
}

fn label(on bool = true) string {
	if on {
		return 'on'
	}
	return 'off'
}

struct Counter {
mut:
	n int
}

fn (mut c Counter) add(delta int = 1) {
	c.n = c.n + delta
}

fn main() {
	println(greet('v'))
	println(greet('v', 'hey'))
	println(greet('v', 'hi', 2))
	println(scale(5))
	println(scale(5, 3))
	println(scale(5, 3, 0))
	println(label())
	println(label(false))
	mut c := Counter{}
	c.add()
	c.add(5)
	println(c.n)
}