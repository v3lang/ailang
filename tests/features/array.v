fn main() {
	mut a := []
	mut i := 0
	for i < 50 {
		a.push(i)
		i = i + 1
	}
	println(a.len)
	println(a[0])
	println(a[49])
	a[0] = 9
	println(a[0])
	mut s := ["x", "yy", "zzz"]
	println(s[2])
	println(s.len)
	mut m := [[1, 2], [3, 4]]
	println(m[1][0])
}
