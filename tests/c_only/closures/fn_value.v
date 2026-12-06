module main

fn add(a int, b int) int {
	return a + b
}

fn mul(a int, b int) int {
	return a * b
}

fn apply(f fn (int, int) int, x int, y int) int {
	return f(x, y)
}

struct Holder {
	op   fn (int, int) int
	name string
}

fn main() {
	f := add
	println(f(2, 3))
	println(f)
	println(apply(add, 4, 5))
	println(apply(mul, 4, 5))

	h := Holder{
		op: add
		name: "add"
	}
	println(h.name)
	println(h.op(6, 7))

	ops := [add, mul]
	println(ops[0](1, 2))
	println(ops[1](1, 2))

	mut chosen := add
	chosen = mul
	println(chosen(3, 3))
}