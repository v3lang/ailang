struct Item {
	n int
}

fn (i Item) plus(k int) int {
	return i.n + k
}

fn main() {
	items := [Item{n: 1}, Item{n: 5}]
	println(items[0].plus(2))
	println(items[1].plus(2))
	m := map[string]Item{'a': Item{n: 9}}
	println(m['a'].plus(1))
}
