// `auth` 的 HTTP 面：Set-Cookie 构造与追加、CSRF 取值、CORS 与预检、安全头。
import auth
import net.http

fn count_set_cookie(r http.Response) int {
	mut n := 0
	for h in r.headers {
		if h.name == 'Set-Cookie' {
			n = n + 1
		}
	}
	return n
}

fn form_request(body string) http.Request {
	mut req := http.Request{}
	req.method = 'POST'
	req.body = body
	mut h := http.Header{}
	h.name = 'Content-Type'
	h.value = 'application/x-www-form-urlencoded'
	req.headers << h
	return req
}

fn main() {
	// cookie：HttpOnly / SameSite / Max-Age / Secure 齐全，非法名回落
	println(auth.session_cookie('vlang_sid', 'abc', 3600, true))
	println(auth.clear_cookie('vlang_sid'))
	println('fallback=${auth.session_cookie('bad name', 'x', 0, false).starts_with('vlang_sid=')}')

	mut r := http.Response{}
	r.text('ok')
	r = auth.with_cookie(r, auth.session_cookie('vlang_sid', 'abc', 3600, false))
	r = auth.with_cookie(r, auth.clear_cookie('other'))
	println('set_cookie=${count_set_cookie(r)} content_type=${r.header('content-type')}')

	// CSRF：表单字段与头都能取，比较恒定且拒绝空侧
	println('csrf_form=${auth.csrf_of(form_request('_csrf=tok123&a=1'))}')
	mut req2 := form_request('a=1')
	mut h2 := http.Header{}
	h2.name = 'X-CSRF-Token'
	h2.value = 'head123'
	req2.headers << h2
	println('csrf_header=${auth.csrf_of(req2)}')
	println('csrf_ok=${auth.csrf_ok('a', 'a')} csrf_diff=${auth.csrf_ok('a', 'b')} csrf_empty=${auth.csrf_ok('', 'a')}')
	println(auth.csrf_input('abcdef'))

	// CORS：白名单精确匹配、预检 204、`*` 与凭据不能共存
	p := auth.new_cors('https://a.com, https://b.com')
	println('allow_a=${auth.cors_allows(p, 'https://a.com')} allow_c=${auth.cors_allows(p, 'https://c.com')}')
	println('allow_empty=${auth.cors_allows(p, '')}')
	mut g := http.Response{}
	g.text('x')
	g = auth.apply_cors(g, p, 'https://a.com')
	println('acao=${g.header('Access-Control-Allow-Origin')} vary=${g.header('Vary')}')
	off := auth.apply_cors(g, p, 'https://c.com')
	println('off=${off.header('Access-Control-Allow-Origin') == ''}')
	pre := auth.preflight(p, 'https://b.com')
	println('pre_status=${pre.status} pre_max=${pre.header('Access-Control-Max-Age')}')
	println('pre_methods=${pre.header('Access-Control-Allow-Methods')}')
	star := auth.preflight(auth.new_cors('*'), 'https://z.com')
	println('star=${star.header('Access-Control-Allow-Origin')}')
	mut with_cred := auth.new_cors('*')
	with_cred.credentials = true
	mut q := http.Response{}
	q.text('z')
	q = auth.apply_cors(q, with_cred, 'https://z.com')
	println('cred_origin=${q.header('Access-Control-Allow-Origin')} cred=${q.header('Access-Control-Allow-Credentials')}')

	// 安全头：https 才带 HSTS；no_store 单独可控
	mut s := http.Response{}
	s.text('y')
	s = auth.security_headers(s, false)
	println('nosniff=${s.header('X-Content-Type-Options')} frame=${s.header('X-Frame-Options')}')
	println('referrer=${s.header('Referrer-Policy')} hsts_http=${s.header('Strict-Transport-Security') == ''}')
	println('csp_len=${s.header('Content-Security-Policy').len}')
	s = auth.security_headers(s, true)
	println('hsts=${s.header('Strict-Transport-Security')}')
	s = auth.no_store(s)
	println('cache=${s.header('Cache-Control')}')

	println('client_ip=${auth.client_ip(http.Request{ peer: '192.168.1.9:5555' })}')
}
