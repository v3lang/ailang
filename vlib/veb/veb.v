// `veb`：在 `net.http` 之上的一层路由框架（P5 的第一块）。
//
// 设计约束来自本子集本身：函数类型的参数不能带 `mut`（`fn (mut Ctx) bool` 在
// codegen 里解析不了），所以处理函数是**只读上下文进、完整响应出**的纯函数——
// `fn (Ctx) http.Response`，中间件是 `fn (Handler) Handler`（用闭包包住 next）。
// 好处是整条链路可以脱网单测：给一个 `http.Request` 就能跑 `dispatch`。
//
// 支持：静态段、`:name` 位置参数、`*rest` 通配尾段、方法区分、`HEAD` 回落 `GET`、
// `OPTIONS` 自动应答、404/405 可替换、App 级与路由级中间件、前缀分组（单层）。
// 不做：正则段、可选段、路由优先级排序（按注册顺序先到先得）。
module veb

import net.http
import strings

// 处理函数：只读上下文 → 完整响应。
pub type Handler = fn (Ctx) http.Response

// 中间件：把 next 包一层。返回闭包即可（`fn [next] (c Ctx) http.Response { ... }`）。
pub type Middleware = fn (Handler) Handler

// 一个位置参数或通配尾段。
pub struct Param {
pub mut:
	name  string
	value string
}

// 传给处理函数的上下文。字段在模块内部可写（dispatch 里填充），到处理函数手上
// 是不变的 Ctx 形参，所以处理函数是纯函数，可以脱网单测：要改响应就在本地建
// `http.Response` 再返回。
pub struct Ctx {
pub mut:
	req    http.Request
	method string
	path   string
	query  string
	route  string
	params []Param
}

// 取 `:name` 或 `*rest` 的值；没有就返回空串。
pub fn (c Ctx) param(name string) string {
	mut i := 0
	for i < c.params.len {
		if c.params[i].name == name {
			return c.params[i].value
		}
		i = i + 1
	}
	return ''
}

pub fn (c Ctx) query_param(name string) string {
	return c.req.query_param(name)
}

pub fn (c Ctx) header(name string) string {
	return c.req.header(name)
}

pub fn (c Ctx) cookie(name string) string {
	return c.req.cookie(name)
}

pub fn (c Ctx) body() string {
	return c.req.body
}

// ---- 响应快捷方式 ----

pub fn (c Ctx) text(body string) http.Response {
	mut r := http.Response{}
	r.text(body)
	return r
}

pub fn (c Ctx) html(body string) http.Response {
	mut r := http.Response{}
	r.html(body)
	return r
}

pub fn (c Ctx) json(body string) http.Response {
	mut r := http.Response{}
	r.json(body)
	return r
}

// 任意状态码 + 纯文本。
pub fn (c Ctx) status(code int, body string) http.Response {
	mut r := http.Response{}
	r.status = code
	r.reason = http.status_text(code)
	r.body = body
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	return r
}

// 302 跳转。
pub fn (c Ctx) redirect(location string) http.Response {
	mut r := http.Response{}
	r.redirect(location)
	return r
}

// 一条注册好的路由。
struct Route {
	method  string
	pattern string
	segs    []string
	h       Handler
	mw      []Middleware
}

// 路由表 + 全局中间件 + 可替换的 404/405。
pub struct App {
pub mut:
	routes []Route
	mw     []Middleware
	prefix string
	nf     Handler
	na     Handler
	has_nf bool
	has_na bool
}

// 新建空应用。
pub fn new_app() App {
	return App{}
}

// ---- 注册 ----

pub fn (mut app App) get(path string, h Handler) {
	app.add('GET', path, h)
}

pub fn (mut app App) post(path string, h Handler) {
	app.add('POST', path, h)
}

pub fn (mut app App) put(path string, h Handler) {
	app.add('PUT', path, h)
}

pub fn (mut app App) patch(path string, h Handler) {
	app.add('PATCH', path, h)
}

pub fn (mut app App) delete(path string, h Handler) {
	app.add('DELETE', path, h)
}

// 当前前缀下的路由统一挂一层中间件。
pub fn (mut app App) use(mw Middleware) {
	app.mw << mw
}

// 进入一个前缀分组（单层：再调一次就换掉当前前缀，不做嵌套栈）。
pub fn (mut app App) group(prefix string) {
	app.prefix = join_path('', prefix)
}

// 退出分组，回到根前缀。
pub fn (mut app App) ungroup() {
	app.prefix = ''
}

// 给下一条注册的路由单独挂中间件（路由级，喜欢用 use_route 也行）。
pub fn (mut app App) add_with(method string, path string, mw []Middleware, h Handler) {
	app.add_route(method, path, mw, h)
}

pub fn (mut app App) add(method string, path string, h Handler) {
	app.add_route(method, path, [], h)
}

pub fn (mut app App) not_found(h Handler) {
	app.nf = h
	app.has_nf = true
}

pub fn (mut app App) method_not_allowed(h Handler) {
	app.na = h
	app.has_na = true
}

fn (mut app App) add_route(method string, path string, mw []Middleware, h Handler) {
	full := join_path(app.prefix, path)
	segs := split_path(full)
	check_pattern(full, segs)
	upper := strings.to_upper(method)
	mut i := 0
	for i < app.routes.len {
		if app.routes[i].method == upper && app.routes[i].pattern == full {
			panic(fill2(msg_dup_route, 'method', upper, 'pattern', full))
		}
		i = i + 1
	}
	mut r := Route{
		method:  upper
		pattern: full
		segs:    segs
		h:       h
		mw:      mw
	}
	app.routes << r
}

// ---- 匹配 ----

// `/a/` 与 `/a` 同一；根路径归一成 `/`；多余斜杠折叠。
pub fn join_path(prefix string, path string) string {
	mut s := path
	if s.len > 0 && s[0..1] != '/' {
		s = '/' + s
	}
	if prefix.len > 0 && prefix != '/' {
		if s == '/' {
			s = prefix
		} else {
			s = prefix + s
		}
	}
	s = strings.replace(s, '//', '/')
	if s.len > 1 && s[s.len - 1..s.len] == '/' {
		s = s[0..s.len - 1]
	}
	if s.len == 0 {
		return '/'
	}
	return s
}

// 路径或模式 → 段列表；根返回空数组。
fn split_path(p string) []string {
	mut s := p
	q := strings.index_of(s, '?')
	if q >= 0 {
		s = s[0..q]
	}
	if s.len > 0 && s[0..1] == '/' {
		s = s[1..]
	}
	for s.len > 0 && s[s.len - 1..s.len] == '/' {
		s = s[0..s.len - 1]
	}
	if s.len == 0 {
		return []string{}
	}
	return strings.split(s, '/')
}

fn check_pattern(pattern string, segs []string) {
	mut i := 0
	for i < segs.len {
		seg := segs[i]
		if seg.len == 0 {
			panic(fill(msg_bad_pattern, 'pattern', pattern))
		}
		if seg[0..1] == ':' && seg.len == 1 {
			panic(fill(msg_bad_param, 'pattern', pattern))
		}
		if seg[0..1] == '*' && i != segs.len - 1 {
			panic(fill(msg_wildcard_not_last, 'pattern', pattern))
		}
		i = i + 1
	}
}

// `*rest` / `*name` 的捕获参数名；裸 `*` 记为 `rest`。
fn wildcard_name(seg string) string {
	if seg.len > 1 {
		return seg[1..]
	}
	return 'rest'
}

// 模式 vs 实际段：成功时返回按出现顺序的参数。
fn match_segs(pattern []string, parts []string) ([]Param, bool) {
	mut params := []Param{}
	mut i := 0
	for i < pattern.len {
		seg := pattern[i]
		if seg[0..1] == '*' {
			name := wildcard_name(seg)
			mut rest := ''
			mut j := i
			for j < parts.len {
				if j > i {
					rest = rest + '/'
				}
				rest = rest + parts[j]
				j = j + 1
			}
			mut p := Param{}
			p.name = name
			p.value = rest
			params << p
			return params, true
		}
		if i >= parts.len {
			return params, false
		}
		if seg[0..1] == ':' {
			mut p := Param{}
			p.name = seg[1..]
			p.value = parts[i]
			params << p
		} else if seg != parts[i] {
			return params, false
		}
		i = i + 1
	}
	if parts.len != pattern.len {
		return params, false
	}
	return params, true
}

// 把中间件按"后注册的在内层"包起来：先包 route 级，再包 app 级。
fn chain(mw []Middleware, h Handler) Handler {
	mut out := h
	mut i := mw.len - 1
	for i >= 0 {
		// 先取到局部变量再调用：`mw[i](out)` 会被解析成泛型调用。
		one := mw[i]
		out = one(out)
		i = i - 1
	}
	return out
}

fn default_not_found(c Ctx) http.Response {
	mut r := http.Response{}
	r.status = 404
	r.reason = http.status_text(404)
	r.body = msg_not_found
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	return r
}

fn default_not_allowed(c Ctx) http.Response {
	mut r := http.Response{}
	r.status = 405
	r.reason = http.status_text(405)
	r.body = msg_method_not_allowed
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	return r
}

// 一次分发：不碰 socket，可直接用构造出来的 `http.Request` 单测。
pub fn (app App) dispatch(req http.Request) http.Response {
	method := strings.to_upper(req.method)
	path := join_path('', http.path_of(req.url))
	query := req.query()
	parts := split_path(path)

	mut allowed := []string{}
	mut i := 0
	for i < app.routes.len {
		r := app.routes[i]
		params, ok := match_segs(r.segs, parts)
		if ok {
			if r.method == method || (method == 'HEAD' && r.method == 'GET') {
				mut ctx := Ctx{}
				ctx.req = req
				ctx.method = method
				ctx.path = path
				ctx.query = query
				ctx.route = r.pattern
				ctx.params = params
				h := chain(r.mw, chain(app.mw, r.h))
				return finish(h(ctx))
			}
			allowed << r.method
		}
		i = i + 1
	}

	mut base := Ctx{}
	base.req = req
	base.method = method
	base.path = path
	base.query = query

	if allowed.len > 0 {
		mut res := http.Response{}
		if method == 'OPTIONS' {
			res.status = 204
			res.reason = http.status_text(204)
			res.set_header('Allow', allow_header(allowed, true))
			return finish(res)
		}
		if app.has_na {
			res = app.na(base)
		} else {
			res = default_not_allowed(base)
		}
		res.set_header('Allow', allow_header(allowed, true))
		return finish(res)
	}

	mut res := http.Response{}
	if app.has_nf {
		res = app.nf(base)
	} else {
		res = default_not_found(base)
	}
	return finish(res)
}

// 405 的 `Allow` 头：去重 + 补 `OPTIONS`；GET 在列时补 `HEAD`。
fn allow_header(methods []string, with_options bool) string {
	mut out := []string{}
	mut i := 0
	for i < methods.len {
		m := methods[i]
		if !contains_str(out, m) {
			out << m
		}
		if m == 'GET' && !contains_str(out, 'HEAD') {
			out << 'HEAD'
		}
		i = i + 1
	}
	if with_options && !contains_str(out, 'OPTIONS') {
		out << 'OPTIONS'
	}
	return strings.join(out, ', ')
}

fn contains_str(items []string, needle string) bool {
	mut i := 0
	for i < items.len {
		if items[i] == needle {
			return true
		}
		i = i + 1
	}
	return false
}

// 处理函数返回零值 Response 时补 200，避免发出 "HTTP/1.1 0" 这种行。
fn finish(res http.Response) http.Response {
	mut out := res
	if out.status == 0 {
		out.status = 200
		out.reason = http.status_text(200)
	}
	return out
}

// 判断"没有配置自定义处理函数"不需要比较函数值：App 里用 has_nf/has_na 显式标记。

// ---- 挂到 net.http 上 ----

// 适配器：把 App 交给 `http.Server.run`。
pub struct AppHandler {
pub mut:
	app App
}

pub fn (h AppHandler) handle(req http.Request) http.Response {
	return h.app.dispatch(req)
}

// 死循环服务。单连接出错不退出（沿用 net.http 的行为）。
// 要读超时或优雅停止，用 `serve_app()` 自己拿 `http.Server` 管，见 `vlib/ops`。
pub fn run(app App, host string, port int) {
	s := serve_app(app, host, port, 0)
	if !s.ok() {
		println(fill2(msg_bind, 'host', host, 'port', '${port}'))
		return
	}
	mut a := AppHandler{}
	a.app = app
	s.run(a)
}

// serve_app 起一个可运维的服务：`timeout_ms > 0` 时给每条连接设读超时。
// 绑定失败不打印，由调用方查 `ok()`；拿到 Server 后自己 `run_handler`，
// 就能另起线程调 `stop()` 优雅停止（串行服务端，当前请求会跑完）。
pub fn serve_app(app App, host string, port int, timeout_ms int) http.Server {
	mut s := http.serve(host, port)
	if !s.ok() {
		return s
	}
	if timeout_ms > 0 {
		s.set_timeout(timeout_ms)
	}
	return s
}

// 只处理一个连接：给测试用，避免 `run` 卡住。
pub fn serve_one(app App, s http.Server) bool {
	mut a := AppHandler{}
	a.app = app
	return s.serve_one(a)
}
