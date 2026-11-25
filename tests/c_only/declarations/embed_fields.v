struct Name {
mut:
	first string
}

struct Person {
mut:
	age int
	Name
}

struct User {
mut:
	id int
	Person
}

fn (p Person) label() string {
	return p.first
}

fn (mut p Person) birthday() {
	p.age = p.age + 1
}

fn (p &Person) years() int {
	return p.age
}

fn main() {
	mut u := User{
		id: 1
		Person: Person{
			age: 20
			Name: Name{first: 'Ann'}
		}
	}
	println(u.first)
	println(u.label())
	u.first = 'Bob'
	u.birthday()
	println(u.first)
	println(u.age)
	println(u.years())
	println(u.Name.first)
	println(u.id)
}
