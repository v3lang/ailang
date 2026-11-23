fn main() {
	mut m := {'a': 1, 'b': 2}
	m['c'] = 3
	println(m.len)
	println(m['a'])
	println(m['missing'])
	println('b' in m)
	println('z' in m)

	mut a := [10, 20, 30, 40]
	s := a[1..3]
	println(s)
	println(s.len)
	println(a[..2])
	println(a[2..])
	println('hello'[1..3])

	mut sum := 0
	for i, x in a {
		sum = sum + x + i
	}
	println(sum)

	mut total := 0
	for k, v in m {
		total = total + v
	}
	println(total)
	println(m.len)

	mut keys := 0
	for k in m {
		keys = keys + 1
	}
	println(keys)

	im := {1: 'one', 2: 'two'}
	println(im[1])
	println(2 in im)

	names := {'x': 'one', 'y': 'two'}
	println(names['nope'])
	println(names.len)

	back := {'b': 'B', 'a': 'A'}
	println(back)
	println(str(back))

	nums := {10: 'ten', 2: 'two', 1: 'one'}
	println(nums)

	walk_map := {'b': 'B', 'a': 'A'}
	mut walk := ''
	for k, v in walk_map {
		walk = walk + k + v
	}
	println(walk)

	for n in nums {
		println(n)
	}

	mut dm := {'b': 2, 'a': 1, 'c': 3}
	dm.delete('b')
	dm.delete('missing')
	println(dm)
	println(dm.len)
	println(dm.keys())
	println(dm.values())

	ks := dm.keys()
	println(ks[0])
	vs := dm.values()
	println(vs[1])

	dm['b'] = 2
	println(dm)
}
