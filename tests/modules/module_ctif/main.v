import kit

fn main() {
	println(kit.label(1))
	println(kit.label('a'))
	println(kit.label([1, 2]))
	println(kit.label(kit.mk_point(3)))
	println(kit.first_or(['a', 'b'], ''))
	println(kit.first_or([]string{}, ''))
	println(kit.first_or([7, 8], 0))
}