struct Point {
	x int
	y int
}

fn main() {
	name := 'world'
	n := 7
	mut items := [10, 20]
	p := Point{x: 3, y: 4}

	println('hello $name')
	println('n=$n bool=${n > 5}')
	println('sum=${n + items[0]}')
	println('point=${p}')
	println('x=$p.x y=$p.y')
	println(r'raw\n$name \$5')
	println(r"quote: 'ok'")
	println('price: \$5')
	println('${items.len}: ${items[1]}')

	s := 'Hello World'
	println(s.to_upper())
	println(s.to_lower())
	println('  pad  '.trim_space())
	println(s.contains('World'))
	println(s.contains('world'))
	println(s.starts_with('He'))
	println(s.ends_with('ld'))
	println(s.index('World'))
	println(s.index('world'))

	println('a-b-c'.split('-'))
	println('abcabc'.replace('a', 'X'))
	println('ab'.repeat(3))
	println('abcdef'.substr(2, 3))
	println('abcdef'.substr(10, 3))
	println('abc'.to_upper().len)

	for part in 'x,y,z'.split(',') {
		println(part)
	}
}
