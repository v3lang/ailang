fn echo(s string) string {
	return s
}

fn main() {
	mut a := 'ab'
	mut b := 'ab'
	println(a == b)
	println(a != 'ac')
	println(a + 'cd')
	println(echo('') == '')
	println('x' + str(12) + 'y')
	println('tab\tline\nend')
	eprintln('this line goes to stderr')
}
