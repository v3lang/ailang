// `task`（P5 第七项）：后台任务 —— 工作池、重试、优雅停止。
//
// 这里只依赖 `sync` / `thread` / `runtime`，不 import `veb` 或 `sqlite`，所以
// 可以在任何程序里用；任务要写库就把 db 句柄捕获进闭包（`sqlite.Db` 是 C 句柄，
// 拷来拷去指向同一连接，跨线程安全）。
//
// 为什么队列用 `sync.Chan` 而不是 `[]Job`：本子集的模块内没有可变全局，而数组
// 字段按值拷贝后 push 会让副本与原件的长度/指针分家，池里的队列必须是一份被
// 所有 worker 共享的状态。`Chan` 是运行时里带锁的有界队列，拷来拷去是同一个
// 句柄，正好当队列用。
//
// 队列里跑的是**位模式**：任务函数值在运行时是 tag 20 的 Value，payload 是堆上
// 的 VFn 指针（闭包捕获环境 `v_clo_env` 也在堆上，见 crt/funcs.c），所以
// `i64(job)` 过 chan、worker 侧再还原调用是安全的 —— 同一份 VFn 被多个 worker
// 只读共享，互不干扰。还原那一层在 C 侧的 `v_fn_bits_call0`，本模块里只声明
// 原型，V 侧永远只搬 `i64`。
//
// 不提供的：任务取消、优先级、跨进程队列、结果回收（任务的产物应写进数据库或
// 日志）。线程数、队列容量、退避参数在构造时定死，运行期不再伸缩。
module task

import thread

// Job is a unit of background work. Returning false means "this attempt failed",
// which is what the retry policy reacts to.
pub type Job = fn () bool

// Calling a function value that crossed the channel as bits lives in the runtime;
// the FFI of this compiler only marshals scalars, so the bridge stays one call wide.
fn C.v_fn_bits_call0(bits i64) i64

// RetryPolicy is the backoff schedule for one job: `attempts` total tries, waiting
// `delay_ms` after the first failure and doubling up to `max_delay_ms`.
pub struct RetryPolicy {
pub:
	attempts     int
	delay_ms     int
	max_delay_ms int
}

// no_retry runs a job exactly once.
pub fn no_retry() RetryPolicy {
	return RetryPolicy{
		attempts:     1
		delay_ms:     0
		max_delay_ms: 0
	}
}

// new_retry builds an exponential backoff policy: `attempts` total tries with the
// first pause of `delay_ms`, doubled each time, capped at 60s. Illegal inputs are
// clamped instead of rejected, so a policy is never unusable.
pub fn new_retry(attempts int, delay_ms int) RetryPolicy {
	mut a := attempts
	if a < 1 {
		a = 1
	}
	mut d := delay_ms
	if d < 0 {
		d = 0
	}
	return RetryPolicy{
		attempts:     a
		delay_ms:     d
		max_delay_ms: 60000
	}
}

// delay_for is the pause after attempt number `attempt` failed (1-based). Pure,
// so the schedule is testable without sleeping.
pub fn (r RetryPolicy) delay_for(attempt int) int {
	if attempt < 1 {
		return 0
	}
	mut d := r.delay_ms
	if d <= 0 {
		return 0
	}
	mut i := 1
	for i < attempt {
		if r.max_delay_ms > 0 && d >= r.max_delay_ms {
			return r.max_delay_ms
		}
		d = d * 2
		i = i + 1
	}
	if r.max_delay_ms > 0 && d > r.max_delay_ms {
		return r.max_delay_ms
	}
	return d
}

// Outcome records what a synchronous run did.
pub struct Outcome {
pub:
	ok       bool
	attempts int
}

// run_once calls the job on the calling thread, without any retry.
pub fn run_once(job Job) bool {
	return C.v_fn_bits_call0(i64(job)) > 0
}

// run_with_retry calls the job on the calling thread, retrying per the policy and
// sleeping between attempts. Useful for one-off work (startup migrations, CLI
// commands) where a worker pool would be overkill.
pub fn run_with_retry(job Job, r RetryPolicy) Outcome {
	mut attempt := 0
	for attempt < r.attempts {
		attempt = attempt + 1
		if C.v_fn_bits_call0(i64(job)) > 0 {
			return Outcome{
				ok:       true
				attempts: attempt
			}
		}
		if attempt < r.attempts {
			d := r.delay_for(attempt)
			if d > 0 {
				thread.sleep(d)
			}
		}
	}
	return Outcome{
		ok:       false
		attempts: attempt
	}
}
