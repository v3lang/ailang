// Four OS threads hammering one shared counter. Only the totals are printed:
// which thread finishes first is the scheduler's business, so the expected
// output stays deterministic.
module main

import runtime
import sync
import thread

fn worker(c sync.Counter, m sync.Mutex, wg sync.WaitGroup, rounds int) {
	mut k := 0
	for k < rounds {
		c.add(1)
		k = k + 1
	}
	m.lock()
	wg.done()
	m.unlock()
}

fn main() {
	runtime.use_threadsafe_alloc()
	println('locked_alloc=${runtime.threadsafe_alloc_on()}')

	c := sync.new_counter()
	wg := sync.new_waitgroup()
	m := sync.new_mutex()

	mut ts := []thread.Thread{}
	mut i := 0
	for i < 4 {
		wg.add(1)
		rounds := 5000
		t := thread.spawn(fn [c, m, wg, rounds] () {
			worker(c, m, wg, rounds)
		})
		ts << t
		i = i + 1
	}
	wg.wait()
	println('threads=${ts.len}')
	println('count=${c.load()}')
	for t in ts {
		t.join()
	}
	println('joined')
	wg.free()
	m.free()
	c.free()
	println('ok')
}