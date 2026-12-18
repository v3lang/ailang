// CORS：白名单 + 预检。默认只放行显式列出的源，`*` 仅在无凭据时回 `*`。
//
// 规范要点（照做，不是我发明的）：
//   - `Access-Control-Allow-Origin: *` 与 `Allow-Credentials: true` 不能同时用；
//     需要带 cookie 时**回显具体 Origin**，并配 `Vary: Origin` 防缓存串味；
//   - 预检（OPTIONS）必须 204 且带 `Allow-Methods` / `Allow-Headers`；
//   - 不在白名单里的源不给任何 CORS 头（浏览器自己会拦）。
module auth

import net.http
import strings

pub struct CorsPolicy {
pub mut:
	origins     string
	methods     string
	headers     string
	max_age_sec int
	credentials bool
}

// new_cors 给出保守默认：只放行 `origins`（逗号分隔），不带凭据。
pub fn new_cors(origins string) CorsPolicy {
	mut p := CorsPolicy{}
	p.origins = origins
	p.methods = 'GET, POST, PUT, PATCH, DELETE, OPTIONS'
	p.headers = 'Content-Type, X-CSRF-Token'
	p.max_age_sec = 600
	return p
}

// cors_allows 判断来源是否在白名单；`*` 放行任意非空来源。
pub fn cors_allows(p CorsPolicy, origin string) bool {
	o := strings.trim_space(origin)
	if o == '' {
		return false
	}
	if strings.trim_space(p.origins) == '*' {
		return true
	}
	for part in strings.split(p.origins, ',') {
		if strings.trim_space(part) == o {
			return true
		}
	}
	return false
}

// apply_cors 给一个普通响应补齐 CORS 头。不在白名单就原样返回。
// 本子集没有 `mut` 形参，所以是「进一个 Response、出一个 Response」。
pub fn apply_cors(r http.Response, p CorsPolicy, origin string) http.Response {
	mut out := r
	if !cors_allows(p, origin) {
		return out
	}
	mut allow := strings.trim_space(origin)
	if strings.trim_space(p.origins) == '*' && !p.credentials {
		allow = '*'
	}
	out.set_header('Access-Control-Allow-Origin', allow)
	out.set_header('Vary', 'Origin')
	if p.credentials {
		out.set_header('Access-Control-Allow-Credentials', 'true')
	}
	if p.max_age_sec > 0 {
		out.set_header('Access-Control-Max-Age', '${p.max_age_sec}')
	}
	return out
}

// preflight 是 OPTIONS 预检响应：204 + 方法/头/缓存时长。
pub fn preflight(p CorsPolicy, origin string) http.Response {
	mut r := http.Response{}
	r.status = 204
	r.reason = http.status_text(204)
	if !cors_allows(p, origin) {
		return r
	}
	mut allow := strings.trim_space(origin)
	if strings.trim_space(p.origins) == '*' && !p.credentials {
		allow = '*'
	}
	r.set_header('Access-Control-Allow-Origin', allow)
	r.set_header('Vary', 'Origin')
	r.set_header('Access-Control-Allow-Methods', p.methods)
	r.set_header('Access-Control-Allow-Headers', p.headers)
	if p.credentials {
		r.set_header('Access-Control-Allow-Credentials', 'true')
	}
	if p.max_age_sec > 0 {
		r.set_header('Access-Control-Max-Age', '${p.max_age_sec}')
	}
	return r
}
