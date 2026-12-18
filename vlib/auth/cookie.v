// Cookie 的构造与下发。为什么单独一个文件：`Response.set_header` 是同名替换，
// 而 `Set-Cookie` 需要**多条共存**（会话 + CSRF + 主题…），必须直接追加头。
module auth

import net.http

pub const default_cookie_name = 'vlang_sid'

// session_cookie 生成一条 `Set-Cookie` 的值。
// `HttpOnly` 防脚本读取、`SameSite=Lax` 挡跨站表单提交（CSRF 的第二道闸）、
// `Secure` 只在 HTTPS 下加（否则本地 http 调试收不到 cookie）。
pub fn session_cookie(name string, id string, max_age_sec int, secure bool) string {
	mut n := name
	if !is_token(n) {
		n = default_cookie_name
	}
	mut v := n + '=' + id + '; Path=/; HttpOnly; SameSite=Lax'
	if max_age_sec > 0 {
		v = v + '; Max-Age=' + '${max_age_sec}'
	}
	if secure {
		v = v + '; Secure'
	}
	return v
}

// clear_cookie 生成把同名 cookie 立刻作废的值（退出登录用）。
pub fn clear_cookie(name string) string {
	mut n := name
	if !is_token(n) {
		n = default_cookie_name
	}
	return n + '=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0'
}

// with_cookie 追加一条 `Set-Cookie`（不覆盖已有同名头）。
// 本子集没有 `mut` 形参，所以是「进一个 Response、出一个 Response」的形态。
pub fn with_cookie(r http.Response, value string) http.Response {
	mut out := r
	mut h := http.Header{}
	h.name = 'Set-Cookie'
	h.value = value
	out.headers << h
	return out
}
