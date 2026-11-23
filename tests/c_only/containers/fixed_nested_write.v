fn main() {
	mut a := [2][3]int{}
	a[0][1] = 4
	a[1][2] = 5
	println(a[0][1])
	println(a[1][2])
	mut b := [2]map[string]int{}
	b[0] = {'a': 1}
	b[1] = {'b': 2}
	println(b[0]['a'])
	println(b[1]['b'])
}
