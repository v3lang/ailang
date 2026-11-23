fn main() {
	m := map[string][]int{'a': [1, 2], 'b': [3]}
	println(m['a'].len)
	println(m['b'][0])
	m2 := map[string]map[string]int{'x': {'y': 7}}
	println(m2['x']['y'])
	println(m.keys().len)
}
