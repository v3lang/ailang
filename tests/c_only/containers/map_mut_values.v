fn main() {
	mut m := map[string]int{'a': 1, 'b': 2}
	m['c'] = 3
	println(m.len)
	println(m['c'])
	m.delete('a')
	println(m.len)
	println(m.keys().len)
	println(m.values().len)
}
