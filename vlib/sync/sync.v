module sync

// P3 的最小同步原语：互斥量、条件变量、WaitGroup、计数器。
//
// 每个类型只包一个 C 侧句柄（`voidptr`），所以**结构体按值拷贝就是共享同一份
// 状态**——这正是把锁递进闭包、再交给 `thread.spawn` 需要的语义：闭包按值捕获
// `Mutex` 时复制的是句柄，不是锁本身。
//
// 句柄由 C 运行时分配（`crt/funcs.c` 的 threads & synchronisation 段）。
// Windows 只用 kernel32 里 TCC 也能导入的原语：互斥量是 CRITICAL_SECTION，
// 条件变量是自动复位事件对象 + 等待者计数（TCC 的 kernel32 导入库没有
// CONDITION_VARIABLE 和 SRW，Interlocked* 也会在加载期报 0xC0000139）。
// POSIX 走 pthread，需要 `-lpthread`。
//
// 两个语义限制（都是平台能力的直接后果，不是实现偷懒）：
//   1. `Cond.wait` 可能虚假唤醒，调用方必须用 `while` 循环重查谓词；
//   2. `Counter` 是锁保护的，不是无锁原子操作。

fn C.v_mutex_new() voidptr
fn C.v_mutex_lock(m voidptr) void
fn C.v_mutex_try_lock(m voidptr) i64
fn C.v_mutex_unlock(m voidptr) void
fn C.v_mutex_free(m voidptr) void

fn C.v_cond_new() voidptr
fn C.v_cond_wait(c voidptr, m voidptr) void
fn C.v_cond_signal(c voidptr) void
fn C.v_cond_broadcast(c voidptr) void
fn C.v_cond_free(c voidptr) void

fn C.v_wg_new() voidptr
fn C.v_wg_add(wg voidptr, n i64) void
fn C.v_wg_done(wg voidptr) void
fn C.v_wg_wait(wg voidptr) void
fn C.v_wg_free(wg voidptr) void

fn C.v_counter_new(initial i64) voidptr
fn C.v_counter_add(h voidptr, delta i64) i64
fn C.v_counter_load(h voidptr) i64
fn C.v_counter_store(h voidptr, value i64) void
fn C.v_counter_free(h voidptr) void

// Mutex is a mutual-exclusion lock. Copying the struct copies the handle.
pub struct Mutex {
pub:
	h voidptr
}

// new_mutex creates an unlocked mutex.
pub fn new_mutex() Mutex {
	return Mutex{
		h: C.v_mutex_new()
	}
}

// lock acquires the mutex, blocking while another thread holds it.
pub fn (m Mutex) lock() {
	C.v_mutex_lock(m.h)
}

// try_lock acquires the mutex if it is free and reports whether it succeeded.
pub fn (m Mutex) try_lock() bool {
	return C.v_mutex_try_lock(m.h) != 0
}

// unlock releases the mutex.
pub fn (m Mutex) unlock() {
	C.v_mutex_unlock(m.h)
}

// free destroys the mutex. The handle must not be used afterwards.
pub fn (m Mutex) free() {
	C.v_mutex_free(m.h)
}

// Cond is a condition variable; it is always used together with a Mutex.
// wait may return spuriously, so re-check the predicate in a `while` loop.
pub struct Cond {
pub:
	h voidptr
}

// new_cond creates a condition variable.
pub fn new_cond() Cond {
	return Cond{
		h: C.v_cond_new()
	}
}

// wait atomically releases `m` and blocks until the condition is signalled,
// then re-acquires `m`.
pub fn (c Cond) wait(m Mutex) {
	C.v_cond_wait(c.h, m.h)
}

// signal wakes one waiter.
pub fn (c Cond) signal() {
	C.v_cond_signal(c.h)
}

// broadcast wakes every waiter.
pub fn (c Cond) broadcast() {
	C.v_cond_broadcast(c.h)
}

// free destroys the condition variable.
pub fn (c Cond) free() {
	C.v_cond_free(c.h)
}

// WaitGroup counts outstanding tasks. `add` before spawning, `done` when a task
// finishes, `wait` blocks until the counter is back to zero.
pub struct WaitGroup {
pub:
	h voidptr
}

// new_waitgroup creates a wait group with a zero counter.
pub fn new_waitgroup() WaitGroup {
	return WaitGroup{
		h: C.v_wg_new()
	}
}

// add increases the counter by `n`.
pub fn (wg WaitGroup) add(n int) {
	C.v_wg_add(wg.h, n)
}

// done marks one task as finished.
pub fn (wg WaitGroup) done() {
	C.v_wg_done(wg.h)
}

// wait blocks until the counter reaches zero.
pub fn (wg WaitGroup) wait() {
	C.v_wg_wait(wg.h)
}

// free destroys the wait group.
pub fn (wg WaitGroup) free() {
	C.v_wg_free(wg.h)
}

// Counter is a 64-bit integer with linearisable read-modify-write.
// 它是锁保护的（不是无锁原子），因为 TCC 在 Windows 上既没有 __sync/__atomic
// 内建，InterlockedExchangeAdd 也导入不了。
pub struct Counter {
pub:
	h voidptr
}

// new_counter creates a counter initialised to zero.
pub fn new_counter() Counter {
	return Counter{
		h: C.v_counter_new(0)
	}
}

// add adds `n` and returns the previous value.
pub fn (c Counter) add(n int) i64 {
	return C.v_counter_add(c.h, n)
}

// load reads the current value.
pub fn (c Counter) load() i64 {
	return C.v_counter_load(c.h)
}

// store overwrites the value.
pub fn (c Counter) store(n int) {
	C.v_counter_store(c.h, n)
}

// free releases the counter.
pub fn (c Counter) free() {
	C.v_counter_free(c.h)
}

fn C.v_chan_new(cap i64) voidptr
fn C.v_chan_send(h voidptr, bits i64) i64
fn C.v_chan_try_send(h voidptr, bits i64) i64
fn C.v_chan_recv(h voidptr) i64
fn C.v_chan_try_recv(h voidptr) i64
fn C.v_chan_last(h voidptr) i64
fn C.v_chan_len(h voidptr) i64
fn C.v_chan_is_closed(h voidptr) i64
fn C.v_chan_close(h voidptr) void
fn C.v_chan_free(h voidptr) void

// Chan is a bounded, thread-safe queue of 64-bit payloads. It is the library
// form of `chan`; the language form (send/receive syntax) is not in this
// subset yet.
//
// Payloads are bits, not references: integers, bools and pointers travel as
// their numeric value, while strings and arrays do not cross a channel. A
// capacity of at least one is required -- there is no unbuffered rendezvous.
// Sending on a closed channel reports failure; receiving drains the buffer and
// then reports failure forever.
pub struct Chan {
pub:
	h voidptr
}

// new_chan creates a channel with room for `cap` values.
pub fn new_chan(cap int) Chan {
	return Chan{
		h: C.v_chan_new(i64(cap))
	}
}

// send blocks while the buffer is full; false means the channel was closed.
pub fn (c Chan) send(bits i64) bool {
	return C.v_chan_send(c.h, bits) > 0
}

// try_send never blocks; false means full or closed.
pub fn (c Chan) try_send(bits i64) bool {
	return C.v_chan_try_send(c.h, bits) > 0
}

// recv blocks until a value is available. false means the channel is closed
// and empty; call `last` to read the value of a successful receive.
pub fn (c Chan) recv() bool {
	return C.v_chan_recv(c.h) > 0
}

// try_recv never blocks.
pub fn (c Chan) try_recv() bool {
	return C.v_chan_try_recv(c.h) > 0
}

// last returns the payload of the most recent successful receive.
pub fn (c Chan) last() i64 {
	return C.v_chan_last(c.h)
}

// len is the number of buffered values.
pub fn (c Chan) len() int {
	return int(C.v_chan_len(c.h))
}

// closed reports whether close has been called.
pub fn (c Chan) closed() bool {
	return C.v_chan_is_closed(c.h) > 0
}

// close wakes every blocked sender and receiver. Buffered values stay
// receivable.
pub fn (c Chan) close() {
	C.v_chan_close(c.h)
}

// free destroys the channel.
pub fn (c Chan) free() {
	C.v_chan_free(c.h)
}