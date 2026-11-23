fn main() {
	s := '  Hello  '.trim_space().to_lower()
	println(s)
	println(s.contains('ell'))
	println(s.replace('l', 'L'))
	parts := 'a,b,c'.split(',')
	println(parts.len)
	println(parts[1])
	println('abc'.substr(1, 2))
	println('abc'.index('b'))
	println('ab'.repeat(3))
}
