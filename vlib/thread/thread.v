module thread

// P3 的最小线程封装：`spawn(fn)` 起一个 OS 线程跑一个无参函数值，`join()` 等它结束。
//
// 没有引入新语法（没有 `spawn foo()`、没有 `chan`/`<-`），因为函数值与闭包已经
// 能表达"要跑什么"：要带参数就把参数捕获进闭包。语法糖版 `spawn`/`chan`/`select`
// 留到下一批，那才需要改语法与代码生成。
//
// 函数值是以位模式（`i64`）交给运行时的：本编译器的 FFI 只搬标量，函数值在
// 运行时是 tag 20 的 Value，payload 就是 VFn 指针，`i64(f)` 恰好取出这个指针，
// C 侧再还原成 Value。这样桥接只有一层，不用教 FFI 认识函数类型。
//
// 起线程前记得调用 `runtime.use_threads()`，否则共享堆上的分配没有加锁。

fn C.v_thread_start_bits(bits i64) voidptr
fn C.v_thread_join(t voidptr) i64
fn C.v_thread_id() i64
fn C.v_thread_sleep(ms i64) void

// Thread is a handle to a running OS thread.
pub struct Thread {
pub:
	h voidptr
}

// spawn starts `f` on a new thread. The thread owns its copy of the closure.
pub fn spawn(f fn ()) Thread {
	return Thread{
		h: C.v_thread_start_bits(i64(f))
	}
}

// join waits for the thread to finish and releases its handle.
pub fn (t Thread) join() {
	C.v_thread_join(t.h)
}

// id returns the identifier of the calling thread.
pub fn id() int {
	return int(C.v_thread_id())
}

// sleep pauses the calling thread for `ms` milliseconds.
pub fn sleep(ms int) {
	C.v_thread_sleep(ms)
}