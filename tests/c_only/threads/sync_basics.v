// Single-threaded exercise of the whole sync surface: the handles and their
// return values work, and freeing them does not touch anything still in use.
module main

import sync

fn main() {
	c := sync.new_counter()
	println('start=${c.load()}')
	println('prev=${c.add(5)}')
	println('prev=${c.add(7)}')
	println('now=${c.load()}')
	c.store(42)
	println('now=${c.load()}')

	m := sync.new_mutex()
	println('free=${m.try_lock()}')
	m.unlock()
	println('free=${m.try_lock()}')
	m.unlock()
	m.lock()
	m.unlock()
	m.free()

	wg := sync.new_waitgroup()
	wg.add(3)
	println('added')
	wg.done()
	wg.done()
	wg.done()
	wg.wait()
	println('waited')
	wg.free()

	c.free()
	println('ok')
}