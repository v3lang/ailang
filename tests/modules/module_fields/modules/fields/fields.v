module fields

pub struct Person {
pub mut:
	nick  string
	score int
}

fn (p Person) label() string {
	return 'p:' + p.nick
}

fn (mut p Person) bump() {
	p.score = p.score + 1
}

pub struct User {
	id int
mut:
	name string
pub:
	code int
pub mut:
	age int
	Person
}

pub fn new_user() User {
	return User{
		id: 1
		name: 'secret'
		code: 7
		age: 20
		Person: Person{
			nick: 'emb'
			score: 30
		}
	}
}

pub fn (u User) tag() string {
	return u.name + '/' + u.Person.nick
}

pub fn (u User) label() string {
	return u.Person.label()
}

pub fn (mut u User) bump() {
	u.Person.bump()
}
