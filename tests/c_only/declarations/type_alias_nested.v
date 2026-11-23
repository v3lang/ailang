type ID = int
type Count = ID
type Lookup = map[string]ID

fn bump(x ID) Count {
	return x + 1
}

fn main() {
	println(bump(2))
	m := map[string]ID{'a': 1, 'b': 2}
	println(m['b'])
	println(m.keys().len)
}
