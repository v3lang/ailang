module main
import fields

fn main() {
	u := fields.new_user()
	println(u.code)
	println(u.age)
	println(u.nick)
	println(u.score)
	println(u.label())

	mut m := fields.new_user()
	m.age = 21
	println(m.age)
	m.bump()
	println(m.score)
	println(m.tag())
}
