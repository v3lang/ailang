// 多维数组的读写；验证 a[i][j] = v 不会误写成外层下标。
fn main() {
	mut m := [[1, 2], [3, 4]]
	m[0][1] = 9
	m[1][0] = 8
	println(m[0][0])
	println(m[0][1])
	println(m[1][0])
	println(m[1][1])

	mut flags := [[true, false], [false, true]]
	flags[0][0] = false
	flags[1][1] = false
	println(flags[0][0])
	println(flags[0][1])
	println(flags[1][0])
	println(flags[1][1])
}
