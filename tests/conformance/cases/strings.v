module main

fn main() {
	s := 'Vlang'
	println(s.len)
	println(s.to_upper())
	println(s.to_lower())
	println(s.contains('lang'))
	println(s.starts_with('V'))
	println(s.ends_with('ng'))
	println(s.replace('lang', 'Lang'))
	println(s[0..2])
	println('a' + 'b')
	println('x' == 'x')
}