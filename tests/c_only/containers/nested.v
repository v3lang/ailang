fn main() {
	mut by_key := map[string][]int{}
	by_key['x'] = [1, 2]
	by_key['y'] = [3]
	by_key['x'][0] = 7
	println(by_key['x'][0])
	println(by_key['x'][1])
	println(by_key['y'][0])

	mut counts := map[string]int{'a': 1, 'b': 2}
	counts['c'] = 3
	println(counts['a'] + counts['b'] + counts['c'])
	println(counts)

	mut typed := map[string][]int{'u': [4], 'v': [5, 6]}
	println(typed['u'][0])
	println(typed['v'][1])

	mut deep := map[string]map[string]int{}
	deep['p'] = {'q': 8}
	println(deep['p']['q'])

	mut deep_sum := 0
	for _outer, inner in deep {
		for _inner, value in inner {
			deep_sum = deep_sum + value
		}
	}
	println(deep_sum)

	mut rows := []map[string]int{}
	rows << {'x': 1}
	rows << {'y': 2}
	rows[0]['x'] = 9
	println(rows[0]['x'])
	println(rows[1]['y'])

	mut row_sum := 0
	for row in rows {
		for _key, value in row {
			row_sum = row_sum + value
		}
	}
	println(row_sum)

	mut list_sum := 0
	for _key, values in by_key {
		for value in values {
			list_sum = list_sum + value
		}
	}
	println(list_sum)

	mut fixed [2]map[string]int
	fixed[0]['x'] = 1
	fixed[1] = {'z': 5}
	println(fixed[0]['x'])
	println(fixed[1]['z'])

	mut literal := [2]map[string]int{}
	literal[1] = {'q': 6}
	println(literal[1]['q'])
	println(literal)
}
