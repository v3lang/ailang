// strings -- concat, len, compare
fn main() {
	mut s := 'V'
	println('start: ' + s)
	s = s + ' 0.0.1'
	println(s)
	println('len = ' + str(s.len))
	if s == 'V 0.0.1' {
		println('equal')
	} else {
		println('not equal')
	}
	println('tab\there')
	println('quote: \'ok\'')
}
