// vlang-board 的脱网 E2E：起真服务、走真 socket，把注册 / 登录 / 会话 / CSRF /
// 列表 / 搜索（含中文）/ 发文 / 评论 / 编辑 / 删除 / 权限 / 管理页 / 静态资源 /
// 语言切换 全跑一遍，断言状态码与页面片段。
//
// 构建并运行（仓库根）：
//   python vlib/compiler/vcc.py examples/web/board/selftest/main.v -o examples/web/board/selftest.exe
//   examples\web\board\selftest.exe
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

const port = 19601
const admin_pass = 'selftest-pass-1'
const cookie_prefix = 'vlang_sid='

// last_segment 取路径最后一段（`/posts/7` → `7`）；本子集没有 rsplit。
fn last_segment(path string) string {
	mut cut := 0
	mut i := 0
	for i < path.len {
		if strings.byte_at(path, i) == 47 {
			cut = i + 1
		}
		i = i + 1
	}
	return path[cut..]
}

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

// form_value 发帖/评论用的表单正文（标题与正文里的空格走 `+`，服务端会解回来）。
fn form_value(title string, body string, csrf string) string {
	return 'title=' + app.url_encode(title) + '&body=' + app.url_encode(body) + '&_csrf=' + csrf
}

fn main() {
	runtime.use_threadsafe_alloc()

	db_path := os.join_path(os.temp_dir(), 'vlang_board_selftest.db')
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

	posts, _perr := orm.count(d, app.posts_model())
	comments, _cerr := orm.count(d, app.comments_model())
	println('seed posts=${posts} comments=${comments}')

	base := os.dir(os.executable())
	pages, terr := app.load_templates(base)
	if terr != '' {
		println('template_err=' + terr)
		d.close()
		return
	}
	cat, xerr := app.load_catalog(base)
	if xerr != '' {
		println('catalog_err=' + xerr)
		d.close()
		return
	}
	println('i18n locales=${cat.locale_count()} keys=${cat.key_count()} missing=${cat.missing().len}')

	langs := app.supported_langs()
	mut store := app.Store{}
	store.db = d
	store.posts = app.posts_model()
	store.comments = app.comments_model()
	store.users = app.users_model()
	store.pages = pages
	store.cat = cat
	store.langs = langs
	store.sess = app.open_sessions(d)
	a := app.build(store, base)

	mut srv := http.serve(bind_host(), port)
	println('bind=${srv.ok()}')
	g := app.new_guard(a, store.sess, app.cookie_name, langs)
	worker := thread.spawn(fn [srv, g] () {
		srv.run(g)
	})
	url := 'http://' + test_host() + ':' + '${port}'

	// 1) 健康检查与静态资源免登录；首页要登录
	h1 := get(url, '/healthz')
	println('healthz=${h1.status} body=${h1.body}')
	st := get(url, '/static/style.css')
	println('static=${st.status} css=${strings.contains(st.header('content-type'), 'text/css')} has_var=${strings.contains(st.body, '--brand')}')
	tr := get(url, '/static/../main.v')
	println('traversal=${tr.status}')
	anon := get(url, '/')
	println('login_required=${anon.status} location=${anon.header('location')}')

	// 2) 登录页、错误口令 401、正确口令发会话
	lp := get(url, '/login')
	println('login_page=${lp.status} zh=${strings.contains(lp.body, '登录')}')
	wrong := post_form(url, '/login', 'name=admin&pass=nope')
	println('login_bad=${wrong.status}')
	good := post_form(url, '/login', 'name=admin&pass=' + admin_pass)
	mut sid := sid_of(good)
	println('login_ok=${good.status} sid_len=${sid.len}')
	sec := get_with(url, '/', sid)
	println('security=${sec.header('x-content-type-options')}')

	// 3) 首页：两篇种子文章、中文文案、CSRF 令牌
	l1 := get_with(url, '/', sid)
	token := csrf_of(l1.body)
	println('home=${l1.status} zh=${strings.contains(l1.body, '共 2 篇')} two=${strings.contains(l1.body, 'Why a router')} csrf_len=${token.len}')

	// 4) 搜索：英文与中文（中文走 UTF-8 百分号编码，服务端要能解回）
	s1 := get_with(url, '/?q=router', sid)
	println('search=${s1.status} hit=${strings.contains(s1.body, 'Why a router')} miss=${!strings.contains(s1.body, '模板引擎')}')
	s2 := get_with(url, '/?q=' + app.url_encode('模板'), sid)
	println('search_cn=${s2.status} hit=${strings.contains(s2.body, '模板引擎')} miss=${!strings.contains(s2.body, 'Why a router')}')

	// 5) 语言切换：写 cookie，之后页面变英文
	en := get_with(url, '/?lang=en', sid)
	println('lang_en=${strings.contains(en.body, 'New post')} cookie=${strings.starts_with(en.header('set-cookie'), 'vlang_lang=en')}')
	back := get_with(url, '/?lang=zh', sid)
	println('lang_zh=${strings.contains(back.body, '写文章')}')

	// 6) 详情页：三条种子评论分散在两篇文章上
	d1 := get_with(url, '/posts/1', sid)
	println('detail=${d1.status} h1=${strings.contains(d1.body, 'Why a router in 300 lines')} by=${strings.contains(d1.body, '由 admin 发布于')}')

	// 7) CSRF：不带令牌 403；带上才建文章
	nc := post_form_with(url, '/posts', 'title=No+Token&body=x', sid)
	println('create_no_csrf=${nc.status}')
	c1 := post_form_with(url, '/posts', form_value('Smoke post', 'first line', token), sid)
	println('create=${c1.status} location=${c1.header('location')}')

	// 8) 新文章的 id：从 Location 里取，再发一条评论
	mut new_id := 0
	loc := c1.header('location')
	if loc != '' {
		id2, ok2 := app.parse_id(last_segment(loc))
		if ok2 {
			new_id = id2
		}
	}
	println('new_id_positive=${new_id > 0}')
	cm := post_form_with(url, '/posts/' + '${new_id}' + '/comments', 'body=' + app.url_encode('nice post') + '&_csrf=' + token, sid)
	println('comment=${cm.status} location=${cm.header('location')}')
	d2 := get_with(url, '/posts/' + '${new_id}', sid)
	println('comment_shown=${strings.contains(d2.body, 'nice post')} count=${strings.contains(d2.body, '评论（1）')}')

	// 9) 编辑表单回填与保存
	e1 := get_with(url, '/posts/' + '${new_id}' + '/edit', sid)
	println('edit_form=${e1.status} filled=${strings.contains(e1.body, 'value="Smoke post"')}')
	u1 := post_form_with(url, '/posts/' + '${new_id}', form_value('Smoke post v2', 'first line', token), sid)
	after, _afound, _aerr := orm.find(d, app.posts_model(), new_id)
	println('update=${u1.status} title=${after.text('title')}')
	d3 := get_with(url, '/posts/' + '${new_id}', sid)
	println('updated_shown=${strings.contains(d3.body, 'Smoke post v2')}')

	// 10) 表单校验 422
	bad := post_form_with(url, '/posts', 'title=&body=&_csrf=' + token, sid)
	println('invalid=${bad.status} msg=${strings.contains(bad.body, '标题不能为空')}')

	// 11) 管理页：管理员 200 且有用户表；普通用户 403
	ad := get_with(url, '/admin', sid)
	println('admin=${ad.status} stats=${strings.contains(ad.body, '位用户')} role=${strings.contains(ad.body, '管理员')} recent=${strings.contains(ad.body, 'Smoke post v2')}')

	// 12) 注册：新用户直接登录；重名与弱口令 422
	reg := post_form(url, '/register', 'name=smoke1&pass=smoke123456')
	mut sid2 := sid_of(reg)
	println('register=${reg.status} sid_len=${sid2.len}')
	uh := get_with(url, '/', sid2)
	println('user_home=${uh.status} name=${strings.contains(uh.body, 'smoke1')} admin_link=${strings.contains(uh.body, 'href="/admin"')}')
	uad := get_with(url, '/admin', sid2)
	println('user_admin=${uad.status}')
	utok := csrf_of(uh.body)
	dup := post_form(url, '/register', 'name=smoke1&pass=smoke123456')
	println('register_dup=${dup.status} msg=${strings.contains(dup.body, '占用')}')
	weak := post_form(url, '/register', 'name=smoke2&pass=x')
	println('register_weak=${weak.status} msg=${strings.contains(weak.body, '密码至少 8 位')}')

	// 13) 权限：普通用户删别人的文章 403，可以评论、可以删自己的评论
	other := post_form_with(url, '/posts/' + '${new_id}' + '/delete', '_csrf=' + utok, sid2)
	println('delete_other=${other.status}')
	uc := post_form_with(url, '/posts/' + '${new_id}' + '/comments', 'body=' + app.url_encode('mine') + '&_csrf=' + utok, sid2)
	println('user_comment=${uc.status}')
	d4 := get_with(url, '/posts/' + '${new_id}', sid2)
	mut own_cid := 0
	at := strings.index_of(d4.body, 'action="/comments/')
	if at >= 0 {
		rest := d4.body[at + 'action="/comments/'.len..]
		cut := strings.index_of(rest, '/delete')
		if cut > 0 {
			cid2, cok := app.parse_id(rest[0..cut])
			if cok {
				own_cid = cid2
			}
		}
	}
	println('own_comment_visible=${own_cid > 0}')
	cd := post_form_with(url, '/comments/' + '${own_cid}' + '/delete', '_csrf=' + utok, sid2)
	println('comment_delete=${cd.status} location=${cd.header('location')}')

	// 14) 普通用户建自己的文章并删掉
	uc2 := post_form_with(url, '/posts', form_value('Mine', 'own body', utok), sid2)
	mut mine_id := 0
	loc2 := uc2.header('location')
	if loc2 != '' {
		id3, ok3 := app.parse_id(last_segment(loc2))
		if ok3 {
			mine_id = id3
		}
	}
	del := post_form_with(url, '/posts/' + '${mine_id}' + '/delete', '_csrf=' + utok, sid2)
	left, _lerr := orm.count(d, app.posts_model())
	println('delete_own=${del.status} left=${left}')

	// 15) 404/400
	nf := get_with(url, '/posts/9999', sid)
	badid := get_with(url, '/posts/abc', sid)
	unknown := get_with(url, '/nope', sid)
	println('missing=${nf.status} bad_id=${badid.status} unknown=${unknown.status}')

	// 16) 管理员删文章（连同评论）
	ad2 := post_form_with(url, '/posts/' + '${new_id}' + '/delete', '_csrf=' + token, sid)
	pf := get_with(url, '/posts/' + '${new_id}', sid)
	gone, _gerr := orm.count(d, app.comments_model())
	println('admin_delete=${ad2.status} gone=${pf.status} comments_left=${gone}')

	// 17) 退出：302 到登录页；旧 cookie 随即失效
	lo := post_form_with(url, '/logout', '_csrf=' + utok, sid2)
	after_logout := get_with(url, '/', sid2)
	println('logout=${lo.status} after_logout=${after_logout.status}')

	// 18) 优雅停止
	srv.stop()
	worker.join()
	println('stopped=${srv.stopped}')

	d.close()
	if os.exists(db_path) {
		os.rm(db_path)
	}
}
