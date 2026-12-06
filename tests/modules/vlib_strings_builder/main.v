import strings

fn main() {
	mut b := strings.new_builder(32)
	b.write_string('hello')
	b.write_string(', ')
	b.write_string('world')
	println(b.str())
	println(b.total)

	mut lines := strings.new_builder(8)
	lines.writeln('a')
	lines.writeln('bc')
	println(lines.str())
	println(lines.total)

	empty := strings.new_builder(0)
	println('[' + empty.str() + ']')

	mut repeated := strings.new_builder(4)
	repeated.write_string(strings.repeat('-', 3))
	println(repeated.str())
	println(repeated.str().len)
}