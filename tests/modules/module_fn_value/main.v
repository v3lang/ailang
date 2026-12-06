import shapes

fn apply(f fn (int) int, x int) int {
	return f(x)
}

fn main() {
	f := shapes.double
	println(f(4))
	println(apply(shapes.double, 5))
	ops := [shapes.double, shapes.triple]
	for op in ops {
		println(op(3))
	}
}