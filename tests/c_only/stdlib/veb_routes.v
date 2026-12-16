// veb 路由：全部走 `dispatch`，不碰 socket，所以能在没有回环的机器上跑。
import net.http
import veb

fn home(c veb.Ctx) http.Response {
	return c.text('home')
}

fn hello(c veb.Ctx) http.Response {
	return c.text('hello ' + c.param('name'))
}

fn files(c veb.Ctx) http.Response {
	return c.text('files ' + c.param('rest'))
}

fn search(c veb.Ctx) http.Response {
	return c.text('q=' + c.query_param('q') + ' page=' + c.query_param('page'))
}

fn me(c veb.Ctx) http.Response {
	return c.json('{"user":"' + c.header('x-user') + '"}')
}

fn only_post(c veb.Ctx) http.Response {
	return c.text('posted ' + c.body())
}

fn custom_404(c veb.Ctx) http.Response {
	return c.status(404, 'nope:' + c.path)
}

// 中间件在用户侧要写成裸函数类型：参数若用 `veb.Handler` 别名声明，
// 闭包捕获后调用会报 `` `veb.Handler` is not callable``（已记进文档）。
fn wrap_a(next fn (veb.Ctx) http.Response) fn (veb.Ctx) http.Response {
	return fn [next] (c veb.Ctx) http.Response {
		mut r := next(c)
		r.set_header('X-A', 'a')
		r.body = 'A(' + r.body + ')'
		return r
	}
}

fn wrap_b(next fn (veb.Ctx) http.Response) fn (veb.Ctx) http.Response {
	return fn [next] (c veb.Ctx) http.Response {
		mut r := next(c)
		r.body = 'B(' + r.body + ')'
		return r
	}
}

fn req_of(method string, target string) http.Request {
	head := method + ' ' + target + ' HTTP/1.1\nHost: x\n\n'
	r, _e := http.parse_request(head)
	return r
}

fn ctype(r http.Response) string {
	mut i := 0
	for i < r.headers.len {
		if r.headers[i].name == 'Content-Type' {
			return r.headers[i].value
		}
		i = i + 1
	}
	return '-'
}

fn show(label string, r http.Response) {
	println(label + ' status=' + '${r.status}' + ' ctype=' + ctype(r) + ' body=[' + r.body + ']')
}

fn main() {
	mut app := veb.new_app()
	app.get('/', home)
	app.get('/hello/:name', hello)
	app.get('/static/:dir/*rest', files)
	app.get('/search', search)
	app.get('/me', me)
	app.post('/post', only_post)

	r := app.dispatch(req_of('GET', '/'))
	show('root', r)
	show('trailing', app.dispatch(req_of('GET', '/hello/bo/')))
	show('param', app.dispatch(req_of('GET', '/hello/bo')))
	show('wild', app.dispatch(req_of('GET', '/static/css/app/site.css')))
	show('wild_one', app.dispatch(req_of('GET', '/static/css/app.css')))
	show('query', app.dispatch(req_of('GET', '/search?q=v+lang&page=2')))
	show('missing', app.dispatch(req_of('GET', '/nope')))

	head_req := req_of('HEAD', '/')
	show('head', app.dispatch(head_req))

	mut hdr_req := req_of('GET', '/me')
	hdr_req.headers << http.Header{name: 'X-User', value: 'ada'}
	show('header', app.dispatch(hdr_req))

	method_r := app.dispatch(req_of('DELETE', '/post'))
	println('405 status=' + '${method_r.status}' + ' allow=' + method_r.header('Allow') + ' body=[' + method_r.body + ']')
	opt := app.dispatch(req_of('OPTIONS', '/post'))
	println('options status=' + '${opt.status}' + ' allow=' + opt.header('Allow') + ' body=[' + opt.body + ']')

	mut body_req := req_of('POST', '/post')
	body_req.body = 'a=1'
	show('post', app.dispatch(body_req))

	// 中间件：先注册 A 再注册 B，调用顺序 A(B(handler))，body 因此是 A(B(...))。
	mut mwapp := veb.new_app()
	mwapp.use(wrap_a)
	mwapp.use(wrap_b)
	mwapp.get('/mw', home)
	mw := mwapp.dispatch(req_of('GET', '/mw'))
	println('mw body=[' + mw.body + '] x-a=' + mw.header('X-A'))

	// 分组：单层前缀，ungroup 回到根。
	mut gapp := veb.new_app()
	gapp.get('/top', home)
	gapp.group('/admin')
	gapp.get('/users/:name', hello)
	gapp.get('/users', home)
	gapp.ungroup()
	gapp.get('/tail', home)
	show('group_top', gapp.dispatch(req_of('GET', '/top')))
	show('group_user', gapp.dispatch(req_of('GET', '/admin/users/42')))
	show('group_index', gapp.dispatch(req_of('GET', '/admin/users')))
	show('group_tail', gapp.dispatch(req_of('GET', '/tail')))

	// 自定义 404。
	mut nfapp := veb.new_app()
	nfapp.get('/only', home)
	nfapp.not_found(custom_404)
	show('custom404', nfapp.dispatch(req_of('GET', '/other')))

	// 路径归一：重复斜杠与末尾斜杠。
	println('join=' + veb.join_path('', '/a//b/') + ' ' + veb.join_path('/admin', '/') + ' ' + veb.join_path('/admin', 'users'))
	// 路由级中间件只作用于这一条路由。
	mut rapp := veb.new_app()
	rapp.add_with('GET', '/route-mw', [wrap_b], home)
	rapp.get('/plain', home)
	println('route_mw=[' + rapp.dispatch(req_of('GET', '/route-mw')).body + '] plain=[' + rapp.dispatch(req_of('GET', '/plain')).body + ']')
}
