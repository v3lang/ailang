fn main() {
	mut xs := []int{}
	mut i := 0
	for i < 200000 {
		xs << i
		i++
	}
	mut sum := 0
	for x in xs {
		sum = sum + x
	}
	println(xs.len)
	println(sum)
}
