// 工作池：`workers` 个线程从一条有界队列里取任务，按重试策略跑完，计数在
// 带锁的 `sync.Counter` 里累加。停止是「关队列 + 等排空 + join」三步。
module task

import runtime
import sync
import thread

// worker_loop is the body of every worker thread. It receives a job handle,
// drains it through the retry policy, and records the outcome. Counters are
// locked handles, so sharing them across threads is safe.
fn worker_loop(ch sync.Chan, r RetryPolicy, started sync.Counter, okc sync.Counter, failc sync.Counter) {
	for ch.recv() {
		started.add(1)
		bits := ch.last()
		mut attempt := 0
		mut ok := false
		for attempt < r.attempts {
			attempt = attempt + 1
			if C.v_fn_bits_call0(bits) > 0 {
				ok = true
				break
			}
			if attempt < r.attempts {
				d := r.delay_for(attempt)
				if d > 0 {
					thread.sleep(d)
				}
			}
		}
		if ok {
			okc.add(1)
		} else {
			failc.add(1)
		}
	}
}

// Pool is a fixed-size set of worker threads over one bounded job queue.
//
// The struct is a bundle of handles: copying it shares the queue, the counters
// and the thread handles, exactly like `sync.Mutex` or `sqlite.Db`. Create one,
// call `start` once, then `submit` / `close`.
pub struct Pool {
pub:
	workers int
	queue   int
	retry   RetryPolicy
	problem string
pub mut:
	ch      sync.Chan
	threads []thread.Thread
	started sync.Counter
	okc     sync.Counter
	failc   sync.Counter
	running bool
}

// new_pool is a pool that runs every job exactly once.
pub fn new_pool(workers int, queue int) Pool {
	return new_pool_with_retry(workers, queue, no_retry())
}

// new_pool_with_retry builds a pool. Out-of-range sizes are clamped to 1 and the
// original value is reported through `problem`, so a misconfiguration is visible
// instead of silently changing the shape of the pool.
pub fn new_pool_with_retry(workers int, queue int, r RetryPolicy) Pool {
	mut w := workers
	mut problem := ''
	if w < 1 {
		problem = fill(msg_workers, 'n', '$workers')
		w = 1
	}
	mut q := queue
	if q < 1 {
		if problem == '' {
			problem = fill(msg_queue, 'n', '$queue')
		}
		q = 1
	}
	return Pool{
		workers: w
		queue:   q
		retry:   r
		problem: problem
		ch:      sync.new_chan(q)
		threads: []thread.Thread{}
		started: sync.new_counter()
		okc:     sync.new_counter()
		failc:   sync.new_counter()
		running: false
	}
}

// start launches the worker threads. Call it once, before `submit`; calling it
// again adds another `workers` threads onto the same queue. It switches the
// allocator to the locked one, which every `thread.spawn` user needs.
pub fn (mut p Pool) start() {
	runtime.use_threadsafe_alloc()
	mut i := 0
	for i < p.workers {
		ch := p.ch
		r := p.retry
		st := p.started
		okc := p.okc
		failc := p.failc
		t := thread.spawn(fn [ch, r, st, okc, failc] () {
			worker_loop(ch, r, st, okc, failc)
		})
		p.threads << t
		i = i + 1
	}
	p.running = true
}

// submit enqueues a job, blocking while the queue is full. False means the pool
// has been stopped (the job was not taken).
pub fn (p Pool) submit(job Job) bool {
	return p.ch.send(i64(job))
}

// try_submit never blocks: false means the queue is full or the pool stopped.
pub fn (p Pool) try_submit(job Job) bool {
	return p.ch.try_send(i64(job))
}

// pending is how many jobs are waiting in the queue.
pub fn (p Pool) pending() int {
	return p.ch.len()
}

// started_count is how many jobs a worker has begun.
pub fn (p Pool) started_count() i64 {
	return p.started.load()
}

// succeeded is how many jobs finished with a truthy result.
pub fn (p Pool) succeeded() i64 {
	return p.okc.load()
}

// failed is how many jobs used up all their attempts.
pub fn (p Pool) failed() i64 {
	return p.failc.load()
}

// completed is the number of jobs that reached a final state.
pub fn (p Pool) completed() i64 {
	return p.okc.load() + p.failc.load()
}

// outstanding is queued plus in-flight work: the number `drain` waits down to 0.
pub fn (p Pool) outstanding() int {
	return p.ch.len() + int(p.started.load() - p.completed())
}

// stopped reports whether the queue has been closed.
pub fn (p Pool) stopped() bool {
	return p.ch.closed()
}

// drain waits until the queue is empty and no worker is still running a job.
// False means `timeout_ms` elapsed first; the pool keeps working, it is only the
// wait that gave up.
pub fn (p Pool) drain(timeout_ms int) bool {
	mut waited := 0
	for p.outstanding() > 0 {
		if waited >= timeout_ms {
			return false
		}
		thread.sleep(5)
		waited = waited + 5
	}
	return true
}

// stop closes the queue: `submit` fails from now on, jobs already queued are
// still received and finished, and workers exit once the queue is empty.
pub fn (mut p Pool) stop() {
	p.ch.close()
	p.running = false
}

// wait joins every worker thread. Call it after `stop`.
pub fn (mut p Pool) wait() {
	mut i := 0
	for i < p.threads.len {
		p.threads[i].join()
		i = i + 1
	}
}

// close is the graceful shutdown: wait up to `settle_ms` for the backlog to
// finish, close the queue, join the workers, then release the handles. Returns
// false when the backlog did not finish in time (the workers were stopped with
// jobs still queued).
pub fn (mut p Pool) close(settle_ms int) bool {
	drained := p.drain(settle_ms)
	p.stop()
	p.wait()
	p.ch.free()
	p.started.free()
	p.okc.free()
	p.failc.free()
	return drained
}
