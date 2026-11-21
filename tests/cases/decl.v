// x = 3 declares an IMMUTABLE name; mut is required for later writes
fn bump(n int) int {
	mut t = n
	t = t + 1
	return t
}
fn main() {
	x = 3
	println(x)
	y := 4
	println(y)
	mut z = 10
	z = z * 2
	z++
	println(z)
	println(bump(41))
}
