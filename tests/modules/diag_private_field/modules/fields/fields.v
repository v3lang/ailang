module fields

pub struct User {
	id int
mut:
	name string
pub:
	code int
pub mut:
	age int
}

pub fn new_user() User {
	return User{
		id: 1
		name: 'a'
		code: 2
		age: 3
	}
}
