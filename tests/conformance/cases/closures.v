fn add(a int, b int) int {
	return a + b
}

fn apply(f fn (int, int) int, x int, y int) int {
	return f(x, y)
}

fn adder(base int) fn (int) int {
	return fn [base] (x int) int {
		return base + x
	}
}

fn main() {
	f := add
	println(f(2, 3))
	println(f)
	println(apply(add, 4, 5))

	mut count := 10
	bump := fn [count] (x int) int {
		return count + x
	}
	count = 99
	println(bump(5))

	plus := adder(100)
	println(plus(1))
	println(plus)

	square := fn (x int) int {
		return x * x
	}
	println(square(7))

	note := fn () {
		println('note')
	}
	note()
	println(note)
}