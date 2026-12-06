import arrays

fn main() {
	mut names := ['pear', 'apple', 'fig']
	names.sort()
	println(names.len)
	for name in names {
		println(name)
	}

	mut ns := [3, 1, 2]
	ns.sort()
	for n in ns {
		println(n)
	}
	println(arrays.sum(ns))

	copied := arrays.sorted_strings(['b', 'a'])
	println(copied[0])
	println(arrays.sorted_ints([2, 1])[0])
	println(arrays.min(ns))
	println(arrays.max(ns))
}