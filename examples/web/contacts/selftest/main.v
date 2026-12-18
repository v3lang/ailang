// Web 版通讯录的脱网 E2E：起真服务、走真 socket，把登录 / 会话 / CSRF / 列表 /
// 搜索 / 新建 / 编辑 / 删除 / 静态资源 / 校验 / 分页全跑一遍，断言状态码和 HTML 片段。
//
// 构建并运行（仓库根）：
//   python vlib/compiler/vcc.py examples/web/contacts/selftest/main.v -o examples/web/contacts/selftest.exe
//   examples\web\contacts\selftest.exe
// 本机拦回环时：`$env:VLANG_TEST_HOST='192.168.1.128'` 再跑（服务端改绑 0.0.0.0）。
module main

import app
import net.http
import orm
import os
import runtime
import sqlite
import strings
import thread

const port = 19501
const page_size = 5
const admin_pass = 'selftest-pass-1'
const cookie_prefix = 'vlang_sid='

fn test_host() string {
	h := os.getenv('VLANG_TEST_HOST')
	if h == '' {
		return '127.0.0.1'
	}
	return h
}

fn bind_host() string {
	if test_host() == '127.0.0.1' {
		return '127.0.0.1'
	}
	return '0.0.0.0'
}

// resolve_lib 与测试里的顺序一致：环境变量 → 系统路径 → 仓库副本。
fn resolve_lib() string {
	g := os.getenv('V_SQLITE_DLL')
	if g != '' {
		return g
	}
	probe := sqlite.open_lib('sqlite3.dll', ':memory:')
	if probe.ok() {
		probe.close()
		return 'sqlite3.dll'
	}
	return 'third/sqlite3/sqlite3.dll'
}

fn get(base string, path string) http.Response {
	return http.get(base + path)
}

// get_with 带上会话 cookie 的 GET。
fn get_with(base string, path string, sid string) http.Response {
	mut req := http.Request{}
	req.method = 'GET'
	req.url = base + path
	if sid != '' {
		req.headers << http.Header{
			name: 'Cookie'
			value: cookie_prefix + sid
		}
	}
	return http.send(req)
}

fn post_form(base string, path string, body string) http.Response {
	return post_form_with(base, path, body, '')
}

// post_form_with 带上会话 cookie 的 POST（表单编码）。
fn post_form_with(base string, path string, body string, sid string) http.Response {
	mut req := http.Request{}
	req.method = 'POST'
	req.url = base + path
	req.body = body
	req.headers << http.Header{
		name: 'Content-Type'
		value: 'application/x-www-form-urlencoded'
	}
	if sid != '' {
		req.headers << http.Header{
			name: 'Cookie'
			value: cookie_prefix + sid
		}
	}
	return http.send(req)
}

// sid_of 从 Set-Cookie 里取会话 id（只认第一个）。
fn sid_of(r http.Response) string {
	for raw in r.set_cookies() {
		if raw.starts_with(cookie_prefix) {
			rest := raw[cookie_prefix.len..]
			semi := strings.index_of(rest, ';')
			if semi > 0 {
				return rest[0..semi]
			}
			return rest
		}
	}
	return ''
}

// csrf_of 从页面里抠隐藏字段 `name="_csrf" value="..."`。
fn csrf_of(body string) string {
	key := 'name="_csrf" value="'
	at := strings.index_of(body, key)
	if at < 0 {
		return ''
	}
	rest := body[at + key.len..]
	end := strings.index_of(rest, '"')
	if end <= 0 {
		return ''
	}
	return rest[0..end]
}

fn main() {
	runtime.use_threadsafe_alloc()

	db_path := os.join_path(os.temp_dir(), 'vlang_contacts_selftest.db')
	if os.exists(db_path) {
		os.rm(db_path)
	}
	d := sqlite.open_lib(resolve_lib(), db_path)
	if !d.ok() {
		println('SKIP: sqlite3 library not found')
		return
	}
	println('db=ok')

	n, serr := app.setup(d, true, admin_pass)
	if serr != '' {
		println('setup_err=' + serr)
		d.close()
		return
	}
	println('migrated=${n}')

	m := app.model()
	seeded, _cerr := orm.count(d, m)
	println('seed=${seeded}')

	base := os.dir(os.executable())
	pages, terr := app.load_templates(base)
	if terr != '' {
		println('template_err=' + terr)
		d.close()
		return
	}
	mut store := app.Store{}
	store.db = d
	store.model = m
	store.pages = pages
	store.sess = app.open_sessions(d)
	a := app.build(store, base)

	mut srv := http.serve(bind_host(), port)
	println('bind=${srv.ok()}')
	g := app.new_guard(a, store.sess, app.cookie_name)
	worker := thread.spawn(fn [srv, g] () {
		srv.run(g)
	})

	url := 'http://' + test_host() + ':' + '${port}'

	// 1) 健康检查放行；未登录访问页面被跳到登录页
	h1 := get(url, '/healthz')
	println('healthz=${h1.status} body=${h1.body}')
	anon := get(url, '/')
	println('login_required=${anon.status} location=${anon.header('location')}')
	lp := get(url, '/login')
	println('login_page=${lp.status} has_form=${strings.contains(lp.body, 'action="/login"')}')

	// 2) 错误口令 401；正确口令发会话 cookie
	wrong := post_form(url, '/login', 'name=admin&pass=nope')
	println('login_bad=${wrong.status}')
	good := post_form(url, '/login', 'name=admin&pass=' + admin_pass)
	mut sid := sid_of(good)
	println('login_ok=${good.status} sid_len=${sid.len}')

	// 3) 登录后的列表：能看到用户名、CSRF 令牌、三条种子数据
	l1 := get_with(url, '/', sid)
	token := csrf_of(l1.body)
	println('list=${l1.status} total3=${strings.contains(l1.body, '共 3 条')} has_ada=${strings.contains(l1.body, 'Ada Lovelace')} has_admin=${strings.contains(l1.body, 'admin')}')
	println('csrf_len=${token.len} security=${l1.header('x-content-type-options')}')

	// 4) 搜索
	s1 := get_with(url, '/?q=grace', sid)
	println('search=${s1.status} hit=${strings.contains(s1.body, 'Grace Hopper')} miss=${!strings.contains(s1.body, 'Ada Lovelace')}')

	// 5) CSRF：不带令牌 403，带上才 302
	nc := post_form_with(url, '/contacts', 'name=No Token&phone=1', sid)
	println('create_no_csrf=${nc.status}')
	c1 := post_form_with(url, '/contacts', 'name=Lin Wei&phone=555-0200&email=lin@example.com&note=guest&_csrf=' + token, sid)
	println('create=${c1.status} location=${c1.header('location')}')
	l2 := get_with(url, '/', sid)
	println('created=${l2.status} has_new=${strings.contains(l2.body, 'Lin Wei')}')

	// 6) 从库里取回新行的 id；编辑表单回填后保存
	rows, _rerr := orm.search_page(d, m, ['name'], 'Lin Wei', 1, 0)
	mut new_id := 0
	if rows.len == 1 {
		new_id = rows[0].id()
	}
	println('new_id_positive=${new_id > 0}')
	e1 := get_with(url, '/contacts/' + '${new_id}' + '/edit', sid)
	println('edit_form=${e1.status} filled=${strings.contains(e1.body, 'value="Lin Wei"')}')
	u1 := post_form_with(url, '/contacts/' + '${new_id}', 'name=Lin Wei 2&phone=555-0201&email=lin@example.com&note=edited&_csrf=' + token, sid)
	after, _ufound, _uerr := orm.find(d, m, new_id)
	println('update=${u1.status} name=${after.text('name')}')

	// 7) 静态资源免登录；目录穿越与缺失 id 都是 404
	st := get(url, '/static/style.css')
	println('static=${st.status} css=${strings.contains(st.header('content-type'), 'text/css')} has_brand=${strings.contains(st.body, '--brand')}')
	tr := get_with(url, '/static/../main.v', sid)
	println('traversal=${tr.status}')
	nf := get_with(url, '/contacts/9999/edit', sid)
	println('missing=${nf.status}')

	// 8) 表单校验 422 回填
	bad := post_form_with(url, '/contacts', 'name=&phone=x&_csrf=' + token, sid)
	println('invalid=${bad.status} msg=${strings.contains(bad.body, '姓名不能为空')}')

	// 9) 分页：补到 8 行，第 2 页只应有 3 行
	mut k := 0
	for k < 4 {
		mut r := orm.new_row()
		r.set_text('name', 'Bulk ' + '${k}')
		_bi, _be := orm.insert(d, m, r)
		k = k + 1
	}
	total, _tcerr := orm.count(d, m)
	p2 := get_with(url, '/?page=2', sid)
	rows2, _r2err := orm.search_page(d, m, app.search_columns(), '', page_size, page_size)
	println('pagination total=${total} page2=${p2.status} rows_page2=${rows2.len} pages2=${strings.contains(p2.body, '第 2 / 2 页')}')

	// 10) 删除（带 CSRF）
	dl := post_form_with(url, '/contacts/' + '${new_id}' + '/delete', '_csrf=' + token, sid)
	left, _lcerr := orm.count(d, m)
	println('delete=${dl.status} left=${left}')

	// 11) 退出：302 到登录页；旧 cookie 随即失效
	lo := post_form_with(url, '/logout', '_csrf=' + token, sid)
	after_logout := get_with(url, '/', sid)
	println('logout=${lo.status} after_logout=${after_logout.status}')

	// 12) 优雅停止
	srv.stop()
	worker.join()
	println('stopped=${srv.stopped}')

	d.close()
	if os.exists(db_path) {
		os.rm(db_path)
	}
}
