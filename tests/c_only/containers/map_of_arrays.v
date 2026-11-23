fn main() {
	m := map[int][]string{1: ['a', 'b'], 2: ['c']}
	for k in [1, 2] {
		println(m[k].len)
	}
	println(m[1][1])
}
