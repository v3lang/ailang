import strings

fn main() {
	println(strings.repeat('ab', 3))
	println(strings.join(['a', 'b', 'c'], '-'))
	println(strings.contains('hello', 'ell'))
	println(strings.starts_with('hello', 'he'))
	println(strings.ends_with('hello', 'lo'))
	println(strings.index_of('hello', 'll'))
	println(strings.trim_space('  x  '))
	println(strings.to_upper('ab'))
	println(strings.split('a,b', ',').len)
	println(strings.replace('a-b', '-', '+'))
}
