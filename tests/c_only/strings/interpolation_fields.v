struct P {
	name string
	n int
}

fn main() {
	p := P{name: 'v', n: 2}
	println('$p.name:$p.n')
	println('${p.n + 1}')
	println(r'$p.name')
	println('price: \$5')
}
