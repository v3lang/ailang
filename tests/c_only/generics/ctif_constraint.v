struct Vec2 {
	x int
	y int
}

fn (v Vec2) plus(o Vec2) Vec2 {
	return Vec2{ x: v.x + o.x, y: v.y + o.y }
}

fn add_twice[T](a T, b T) T {
	$if T is int {
		return a + b + a + b
	} $else $if T is string {
		return a + b + a
	} $else {
		return a
	}
}

fn main() {
	println(add_twice(1, 2))
	println(add_twice('ab', 'cd'))
	v := add_twice(Vec2{ x: 1, y: 1 }, Vec2{ x: 2, y: 2 })
	println(v.x)
	println(v.y)
}