module main

fn adder(base int) fn (int) int {
	return fn [base] (x int) int {
		return base + x
	}
}

fn main() {
	mut count := 10
	bump := fn [count] (x int) int {
		return count + x
	}
	count = 99
	println(bump(5))

	double := fn [count] (x int) int {
		return count * x
	}
	println(double(2))

	plus := adder(100)
	println(plus(1))
	println(plus)

	outer := 3
	chain := fn [outer] (x int) int {
		inner := fn [x, outer] (y int) int {
			return x + y + outer
		}
		return inner(10)
	}
	println(chain(4))
}