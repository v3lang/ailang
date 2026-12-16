// `ops`：服务运维面（P5 第四项）——健康检查、限流、超时与优雅停止的粘合层。
//
// 这里只放**可脱网测试**的部分：健康检查 handler、令牌桶算法、客户端分桶键、429 响应。
// 真正的超时与优雅停止在 `net.http.Server` 上：
//   `s.set_timeout(ms)` 给每条连接设读超时（慢客户端不会一直占住），
//   `s.stop()` 停 accept（串行服务端，当前请求会跑完）——见 `serve_run` 示例。
//
// 限流为什么不做成“中间件 + 内部状态”：本子集的闭包按值捕获，模块内没有可变全局，
// 状态必须由调用方持有。所以 `allow` 是纯函数：传进 (tokens, last_ms)，传出新的
// (tokens, last_ms) 与是否放行；调用方把两个数存进自己的 map 即可。
module ops

import net.http
import strings
import time
import veb

// health 是健康检查：只要进程能应答就 200。用于 liveness 探针。
pub fn health() veb.Handler {
	text_ok := msg_ok
	return fn [text_ok] (c veb.Ctx) http.Response {
		mut r := http.Response{}
		r.status = 200
		r.set_header('Content-Type', 'text/plain; charset=utf-8')
		r.set_header('Cache-Control', 'no-store')
		r.body = text_ok
		return r
	}
}

// ready 是就绪检查：依赖没就绪时由调用方传 false，返回 503。
pub fn ready(ok bool) veb.Handler {
	text_ready := msg_ready
	text_not_ready := msg_not_ready
	return fn [ok, text_ready, text_not_ready] (c veb.Ctx) http.Response {
		mut r := http.Response{}
		r.set_header('Content-Type', 'text/plain; charset=utf-8')
		r.set_header('Cache-Control', 'no-store')
		if ok {
			r.status = 200
			r.body = text_ready
		} else {
			r.status = 503
			r.body = text_not_ready
		}
		return r
	}
}

// strip_port 去掉 `ip:port` 的端口。返回不含 ':' 或最后一个 ':' 前无内容时原样返回。
fn strip_port(p string) string {
	mut idx := -1
	mut i := 0
	for i < p.len {
		if strings.byte_at(p, i) == 58 {
			idx = i
		}
		i = i + 1
	}
	if idx > 0 {
		return p[0..idx]
	}
	return p
}

// client_key 取限流的分桶键：优先 `Request.peer`（服务端填的 `ip:port`）。
//
// 只有 `port` 的差异不该分桶，所以去掉端口只留 IP；`Request.peer` 为空时退到
// `X-Forwarded-For` 的第一段，再为空给 `'-'`（所有未知客户端共用一个桶）。
pub fn client_key(req http.Request) string {
	p := strings.trim_space(req.peer)
	if p != '' {
		return strip_port(p)
	}
	xff := strings.trim_space(req.header('x-forwarded-for'))
	if xff != '' {
		comma := strings.index_of(xff, ',')
		if comma > 0 {
			return strings.trim_space(xff[0..comma])
		}
		return xff
	}
	return '-'
}

// allow 是令牌桶：capacity 个令牌、每 refill_ms 毫秒补 1 个（补到 capacity 为止）。
//
// 传进上次的 `(tokens, last_ms)`，返回新的 `(tokens, last_ms)` 与是否放行。
// 纯函数：同样的输入永远给同样的输出，所以能直接单测；状态由调用方保存。
pub fn allow(tokens int, last_ms i64, now_ms i64, capacity int, refill_ms int) (int, i64, bool) {
	mut t := tokens
	mut cap := capacity
	mut refill := refill_ms
	if cap < 1 {
		cap = 1
	}
	if refill < 1 {
		refill = 1
	}
	if t > cap {
		t = cap
	}
	if t < 0 {
		t = 0
	}
	mut last := last_ms
	if last <= 0 {
		// 第一次见到这个键：满桶、时钟对齐到当前时刻。
		return cap - 1, now_ms, true
	}
	if now_ms > last {
		gained := int((now_ms - last) / i64(refill))
		if gained > 0 {
			t = t + gained
			if t > cap {
				t = cap
			}
			last = last + i64(gained) * i64(refill)
		}
	}
	if t <= 0 {
		return 0, last, false
	}
	return t - 1, last, true
}

// retry_after_ms 估算还要等多久才有一个令牌（给 `Retry-After` 用，向上取整到秒）。
pub fn retry_after_sec(tokens int, last_ms i64, now_ms i64, refill_ms int) int {
	if tokens > 0 {
		return 0
	}
	mut refill := refill_ms
	if refill < 1 {
		refill = 1
	}
	mut wait := i64(refill)
	if last_ms > 0 {
		wait = i64(refill) - (now_ms - last_ms)
	}
	if wait < 0 {
		wait = 0
	}
	sec_v := int((wait + 999) / 1000)
	mut sec := sec_v
	if sec < 1 {
		sec = 1
	}
	return sec
}

// too_many 是 429 响应，带 `Retry-After` 与固定的纯文本正文。
pub fn too_many(retry_after int) http.Response {
	mut r := http.Response{}
	r.status = 429
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	r.set_header('Retry-After', '${retry_after}')
	r.set_header('Cache-Control', 'no-store')
	r.body = msg_too_many
	return r
}

// uptime_text 把毫秒数写成 `1d2h3m4s`／`12s` 这样的短文本，供 /metrics 之类使用。
pub fn uptime_text(ms i64) string {
	mut v := ms
	if v < 0 {
		v = 0
	}
	sec := v / 1000
	days := sec / 86400
	hours := (sec % 86400) / 3600
	mins := (sec % 3600) / 60
	secs := sec % 60
	mut out := ''
	if days > 0 {
		out = '${days}d'
	}
	if days > 0 || hours > 0 {
		out = out + '${hours}h'
	}
	if days > 0 || hours > 0 || mins > 0 {
		out = out + '${mins}m'
	}
	return out + '${secs}s'
}

// now_ms 是 `time.now_ms()` 的别名，让调用方少 import 一个模块。
pub fn now_ms() i64 {
	return time.now_ms()
}
