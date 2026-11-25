module main
import fields

fn main() {
	mut u := fields.new_user()
	u.code = 5
	println(u.code)
}
