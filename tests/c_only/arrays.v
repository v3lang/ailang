struct Bag {
	nums [3]int
	tags []string
}

fn main() {
	mut a := []int{}
	println(a)
	a << 3
	a << 1
	a << 2
	println(a)
	println(a.len)
	println(a[1])

	a.sort()
	println(a)
	b := a.sorted()
	println(b)

	mut words := []string{}
	words << 'b'
	words << 'a'
	println(words)
	words.sort()
	println(words)

	mut c := [3]int{}
	println(c)
	println(c.len)
	c[1] = 9
	println(c)

	mut d := [3]int{3, 1, 2}
	println(d)
	d.sort()
	println(d)

	e := [2]string{'b', 'a'}
	println(e)

	mut nested := [2][3]int{}
	println(nested)
	nested[1][0] = 7
	println(nested)
	println(nested[1].len)

	blank := Bag{}
	println(blank)
	full := Bag{nums: [3]int{1, 2, 3}, tags: []string{'x'}}
	println(full)

	dec := []int{10, 20}
	println(dec)

	println(1 << 3)
	println(16 >> 2)
	println((1 << 3) + (16 >> 2))
}
