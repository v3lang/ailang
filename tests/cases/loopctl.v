// break / continue
fn main() {
	mut i := 0
	for i < 10 {
		i++
		if i % 2 == 0 {
			continue
		}
		if i > 7 {
			break
		}
		println(i)
	}
	println('done at ' + str(i))
}
