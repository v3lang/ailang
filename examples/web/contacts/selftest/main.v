// Web 版通讯录的脱网 E2E：起真服务、走真 socket，把列表 / 搜索 / 新建 / 编辑 /
// 删除 / 静态资源 / 校验 / 分页全跑一遍，断言状态码和 HTML 片段。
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
import veb

const port = 19501
const page_size = 5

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

fn post_form(base string, path string, body string) http.Response {
	mut req := http.Request{}
	req.method = 'POST'
	req.url = base + path
	req.body = body
	req.headers << http.Header{
		name: 'Content-Type'
		value: 'application/x-www-form-urlencoded'
	}
	return http.send(req)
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

	n, serr := app.setup(d, true)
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
	a := app.build(store, base)

	mut srv := http.serve(bind_host(), port)
	println('bind=${srv.ok()}')
	worker := thread.spawn(fn [srv, a] () {
		mut h := veb.AppHandler{}
		h.app = a
		srv.run(h)
	})

	url := 'http://' + test_host() + ':' + '${port}'

	// 1) 健康检查 + 列表
	h1 := get(url, '/healthz')
	println('healthz=${h1.status} body=${h1.body}')
	l1 := get(url, '/')
	println('list=${l1.status} total3=${strings.contains(l1.body, '共 3 条')} has_ada=${strings.contains(l1.body, 'Ada Lovelace')}')

	// 2) 搜索：命中 Grace、没命中 Ada；分页链接带上编码后的 q
	s1 := get(url, '/?q=grace')
	println('search=${s1.status} hit=${strings.contains(s1.body, 'Grace Hopper')} miss=${!strings.contains(s1.body, 'Ada Lovelace')}')

	// 3) 新建：302 回列表，列表里能看到
	c1 := post_form(url, '/contacts', 'name=Lin Wei&phone=555-0200&email=lin@example.com&note=guest')
	println('create=${c1.status} location=${c1.header('location')}')
	l2 := get(url, '/')
	println('created=${l2.status} has_new=${strings.contains(l2.body, 'Lin Wei')}')

	// 4) 从库里取回新行的 id（真实 id 才算数，页面里的链接就是它）
	rows, _rerr := orm.search_page(d, m, ['name'], 'Lin Wei', 1, 0)
	mut new_id := 0
	if rows.len == 1 {
		new_id = rows[0].id()
	}
	println('new_id_positive=${new_id > 0}')

	// 5) 编辑表单回填 + 保存
	e1 := get(url, '/contacts/' + '${new_id}' + '/edit')
	println('edit_form=${e1.status} filled=${strings.contains(e1.body, 'value="Lin Wei"')}')
	u1 := post_form(url, '/contacts/' + '${new_id}', 'name=Lin Wei 2&phone=555-0201&email=lin@example.com&note=edited')
	after, _ufound, _uerr := orm.find(d, m, new_id)
	println('update=${u1.status} name=${after.text('name')}')

	// 6) 静态资源 + 目录穿越
	st := get(url, '/static/style.css')
	println('static=${st.status} css=${strings.contains(st.header('content-type'), 'text/css')} has_brand=${strings.contains(st.body, '--brand')}')
	tr := get(url, '/static/../main.v')
	println('traversal=${tr.status}')

	// 7) 404 与表单校验
	nf := get(url, '/contacts/9999/edit')
	println('missing=${nf.status}')
	bad := post_form(url, '/contacts', 'name=&phone=x')
	println('invalid=${bad.status} msg=${strings.contains(bad.body, '姓名不能为空')}')

	// 8) 分页：补到 7 行，第 2 页只应有 2 行
	mut k := 0
	for k < 4 {
		mut r := orm.new_row()
		r.set_text('name', 'Bulk ' + '${k}')
		_bi, _be := orm.insert(d, m, r)
		k = k + 1
	}
	total, _tcerr := orm.count(d, m)
	p2 := get(url, '/?page=2')
	rows2, _r2err := orm.search_page(d, m, app.search_columns(), '', page_size, page_size)
	println('pagination total=${total} page2=${p2.status} rows_page2=${rows2.len} pages2=${strings.contains(p2.body, '第 2 / 2 页')}')

	// 9) 删除 + 删后计数
	dl := post_form(url, '/contacts/' + '${new_id}' + '/delete', '')
	left, _lcerr := orm.count(d, m)
	println('delete=${dl.status} left=${left}')

	// 10) 优雅停止
	srv.stop()
	worker.join()
	println('stopped=${srv.stopped}')

	d.close()
	if os.exists(db_path) {
		os.rm(db_path)
	}
}
