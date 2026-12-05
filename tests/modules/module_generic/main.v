import shapes

fn main() {
	println(shapes.max_of(3, 9))
	println(shapes.max_of<string>("a", "z"))
	println(shapes.max_of<int>(10, 4))
	nums := [5, 6, 7]
	println(shapes.first_or(nums, 0))
	println(shapes.first_or([]string{}, "none"))
	println(shapes.repeat("x", 3))
	println(shapes.repeat(2, 2))
}