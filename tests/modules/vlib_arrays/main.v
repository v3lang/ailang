import arrays

fn main() {
	xs := [3, 1, 2]
	println(arrays.sum(xs))
	println(arrays.min(xs))
	println(arrays.max(xs))
	println(arrays.contains(xs, 2))
	println(arrays.index_of(xs, 1))
	println(arrays.reverse(xs))
}
