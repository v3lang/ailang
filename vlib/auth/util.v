// `auth`（P5 第六项）：认证与会话的安全原语。
//
// 这里只做**可脱网测试**的纯逻辑：口令哈希、会话表、CSRF、CORS、安全头。
// 不 import `veb`，避免 `veb`↔`auth` 的循环依赖；中间件在应用侧用闭包工厂写。
//
// 会话为什么存 SQLite 而不是进程内 map：本子集的闭包按值捕获、模块内没有可变
// 全局，数组字段按值拷贝后 push 会让副本和原件的长度/指针分家；而 `sqlite.Db`
// 是 C 句柄，拷来拷去指向同一连接。存表还顺带获得重启不丢会话、可多进程共享。
module auth

import net.http
import strings

// safe_equal 恒定工作量比较：长度不同立刻 false（长度不是秘密），
// 其余逐字节累加差异，不在第一个不同处提前返回。
pub fn safe_equal(a string, b string) bool {
	if a.len != b.len {
		return false
	}
	mut diff := 0
	mut i := 0
	for i < a.len {
		if strings.byte_at(a, i) != strings.byte_at(b, i) {
			diff = diff + 1
		}
		i = i + 1
	}
	return diff == 0
}

// is_token 判断字符串是否只含 RFC 7230 的 token 字符（cookie 名用）。
pub fn is_token(s string) bool {
	if s.len == 0 {
		return false
	}
	mut i := 0
	for i < s.len {
		c := strings.byte_at(s, i)
		mut ok := false
		if c >= 48 && c <= 57 {
			ok = true
		} else if c >= 65 && c <= 90 {
			ok = true
		} else if c >= 97 && c <= 122 {
			ok = true
		} else if c == 45 || c == 46 || c == 95 {
			ok = true
		}
		if !ok {
			return false
		}
		i = i + 1
	}
	return true
}

// client_ip 取客户端 IP（与 `ops.client_key` 同口径，但这里不依赖 ops）：
// 优先服务端填的 `peer`（去掉端口），其次 `X-Forwarded-For` 的第一段。
pub fn client_ip(req http.Request) string {
	p := strings.trim_space(req.peer)
	if p != '' {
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
