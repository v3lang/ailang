struct Num {
	v int
}

struct Txt {
	s string
}

type Val = Num | Txt

fn total(items []Val) int {
	mut sum := 0
	for item in items {
		sum = sum + match item {
			Num { item.v }
			Txt { item.s.len }
		}
	}
	return sum
}

fn main() {
	mut cur Val
	println(cur is Num)
	println(cur is Txt)
	cur = Txt{'hi'}
	println(cur is Txt)
	mut m := map[string]Val{}
	m['a'] = Num{3}
	m['b'] = Txt{'abcd'}
	println(m['a'] is Num)
	println(m['b'] is Txt)
	println(total([m['a'], m['b']]))
}