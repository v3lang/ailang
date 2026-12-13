module time

// P3 OS 层的时间原语：wall clock（epoch 毫秒/秒）与单调时钟。
//
// 单调时钟只用于测量时长，不是墙钟：Windows 走 QPC，POSIX 走
// CLOCK_MONOTONIC。墙钟在系统改时间时会跳，别拿它算耗时。
//
// 错误文案不进这里，运行时的诊断统一在 vlib/compiler/crt/messages.h。

fn C.v_time_now_ms() i64
fn C.v_time_mono_ms() i64
fn C.v_time_unix_s() i64
fn C.v_time_sleep_ms(ms i64) void

// now_ms returns milliseconds since the Unix epoch.
pub fn now_ms() i64 {
	return C.v_time_now_ms()
}

// unix returns seconds since the Unix epoch.
pub fn unix() i64 {
	return C.v_time_unix_s()
}

// mono_ms is a monotonic millisecond counter for measuring elapsed time.
pub fn mono_ms() i64 {
	return C.v_time_mono_ms()
}

// elapsed_ms is the difference of two mono_ms readings.
pub fn elapsed_ms(start i64) i64 {
	return mono_ms() - start
}

// sleep_ms pauses the calling thread.
pub fn sleep_ms(ms int) {
	C.v_time_sleep_ms(i64(ms))
}
