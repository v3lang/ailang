// 安全响应头：逐条给默认值，HTTPS 下再补 HSTS。
//
// CSP 用最保守的 `default-src 'self'`，样式与脚本都不许内联——示例页面的
// `<style>`/`<script>` 因此全部挪到 `public/` 下；要放宽就在调用点改这一条。
module auth

import net.http

const csp_default = "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'self'"
const hsts_value = 'max-age=31536000; includeSubDomains'

// security_headers 给响应补安全头；`https` 为真时额外下发 HSTS。
// 本子集没有 `mut` 形参：进一个 Response，出一个补好头的 Response。
pub fn security_headers(r http.Response, https bool) http.Response {
	mut out := r
	out.set_header('X-Content-Type-Options', 'nosniff')
	out.set_header('X-Frame-Options', 'DENY')
	out.set_header('Referrer-Policy', 'no-referrer')
	out.set_header('Permissions-Policy', 'geolocation=(), microphone=(), camera=()')
	out.set_header('Content-Security-Policy', csp_default)
	if https {
		out.set_header('Strict-Transport-Security', hsts_value)
	}
	return out
}

// no_store 让浏览器/代理都别缓存（登录页、会话相关响应）。
pub fn no_store(r http.Response) http.Response {
	mut out := r
	out.set_header('Cache-Control', 'no-store')
	return out
}
