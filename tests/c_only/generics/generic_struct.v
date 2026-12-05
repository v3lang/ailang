module main

struct Pos {
	x int
	y int
}

fn identity[T](value T) T {
	return value
}

fn find[T](items map[string]T, key string) ?T {
	if key in items {
		return items[key]
	}
	return none
}

fn or_zero[T](items map[string]T, key string) T {
	return find(items, key) or { 0 }
}

fn main() {
	p := identity(Pos{1, 2})
	println(p.x)
	println(identity(Pos{3, 4}).y)
	m := {'a': 11, 'b': 22}
	println(find(m, 'a') or { 0 })
	println(find(m, 'zz') or { 7 })
	println(or_zero(m, 'b'))
	println(or_zero(m, 'zz'))
}