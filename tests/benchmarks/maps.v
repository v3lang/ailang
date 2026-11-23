fn main() {
	mut m := map[string]int{}
	mut i := 0
	for i < 20000 {
		m['k' + str(i)] = i
		i++
	}
	mut sum := 0
	mut j := 0
	for j < 20000 {
		sum = sum + m['k' + str(j)]
		j++
	}
	println(m.len)
	println(sum)
}
