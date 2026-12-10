// Producer / consumer over Mutex + Cond. The waiter re-checks its predicate in
// a `while` style loop because a condvar wait may return spuriously (on Windows
// the event object can hold a signal issued before the wait started).
module main

import runtime
import sync
import thread

fn main() {
	runtime.use_threadsafe_alloc()
	m := sync.new_mutex()
	cv := sync.new_cond()
	slot := sync.new_counter()
	woke := sync.new_counter()

	t := thread.spawn(fn [m, cv, slot, woke] () {
		mut rounds := 0
		mut done := false
		for rounds < 500 {
			m.lock()
			for slot.load() < 100 {
				cv.wait(m)
				rounds = rounds + 1
			}
			woke.add(1)
			done = true
			m.unlock()
			if done {
				rounds = 500
			}
		}
	})

	mut i := 0
	for i < 100 {
		m.lock()
		slot.add(1)
		cv.signal()
		m.unlock()
		thread.sleep(1)
		i = i + 1
	}
	m.lock()
	cv.broadcast()
	m.unlock()

	t.join()
	println('woke=${woke.load()}')
	println('slot=${slot.load()}')
	cv.free()
	m.free()
	slot.free()
	woke.free()
	println('ok')
}