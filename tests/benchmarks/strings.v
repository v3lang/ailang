fn main() {
	mut s := ""
	mut i := 0
	for i < 5000 {
		s = s + "abcdefghij"
		i++
	}
	println(s.len)
}
