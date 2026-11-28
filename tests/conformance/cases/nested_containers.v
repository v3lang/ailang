module main

fn main() {
	m := {'a': [1, 2], 'b': [3]}
	println(m['a'][0])
	mut rows := []map[string]int{}
	rows << {'x': 1}
	println(rows[0]['x'])
}