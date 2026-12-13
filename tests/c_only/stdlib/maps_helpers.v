import maps

fn main() {
	a := {
		'x': '1'
		'y': '2'
	}
	b := {
		'y': '9'
		'z': '3'
	}
	println(maps.keys_sorted_str(a))
	println(maps.has_key(a, 'x'))
	println(maps.has_key(a, 'q'))
	println(maps.get_or(a, 'q', 'def'))
	println(maps.get_or(a, 'x', 'def'))
	println(maps.equal_str(a, maps.clone_str(a)))
	println(maps.equal_str(a, b))

	merged := maps.merge_str(a, b)
	println(maps.pairs_text(merged, ','))
	println(merged.len)

	nums := {
		'a': 3
		'b': 1
		'c': 2
	}
	println(maps.values_sorted_int(nums))
	println(maps.sum_int(nums))
	println(maps.get_or_int(nums, 'b', 0))
	println(maps.get_or_int(nums, 'zz', -1))
	println(maps.has_key_int(nums, 'c'))
	println(maps.keys_sorted_int(nums))
	more := {
		'd': 4
	}
	println(maps.sum_int(maps.merge_int(nums, more)))

	parsed := maps.from_pairs(['k=1', 'j = 2 ', 'bad', '=3', 'e=', 'u=a=b'])
	println(maps.pairs_text(parsed, ';'))
	println(parsed.len)

	// 克隆是深拷贝的独立存储：改副本不动原件
	mut copy := maps.clone_str(a)
	copy['x'] = '99'
	println(a['x'])
	println(copy['x'])
}
