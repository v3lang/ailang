module main

struct Stack[T] {
mut:
	items []T
}

fn (s Stack[T]) size() int {
	return s.items.len
}

fn (mut s Stack[T]) push(v T) {
	s.items << v
}

fn (s Stack[T]) top() T {
	return s.items[s.items.len - 1]
}

fn new_stack[T]() Stack[T] {
	return Stack[T]{items: []T{}}
}

fn main() {
	mut s := new_stack[int]()
	s.push(1)
	s.push(2)
	s.push(3)
	println(s.size())
	println(s.top())
	println(s.items[0])
	mut w := new_stack[string]()
	w.push('a')
	w.push('b')
	println(w.size())
	println(w.top())
	mut empty := Stack[f64]{}
	println(empty.size())
	empty.push(1.5)
	println(empty.top())
}