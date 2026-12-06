module main

fn sum(prefix string, xs ...int) string {
	mut total := 0
	for x in xs {
		total = total + x
	}
	return '${prefix}: ${total}'
}

fn join(sep string, parts ...string) string {
	mut out := ''
	for i, part in parts {
		if i > 0 {
			out = out + sep
		}
		out = out + part
	}
	return out
}

fn first_or(fallback int, xs ...int) int {
	mut picked := fallback
	for i, x in xs {
		if i == 0 {
			picked = x
		}
	}
	return picked
}

fn main() {
	println(sum('zero'))
	println(sum('one', 7))
	println(sum('three', 1, 2, 3))
	nums := [4, 5, 6]
	println(sum('spread', nums...))
	println(join('-', 'a', 'b', 'c'))
	println(join(','))
	println(first_or(-1))
	println(first_or(-1, 9, 8))
}