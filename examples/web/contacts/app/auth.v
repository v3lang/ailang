// 登录/退出与会话（P5 第六项）：用户表、口令校验、cookie 下发、请求守卫。
//
// 分层：哈希与会话表在 `vlib/auth`（可脱网单测）；这里只做「取用户 → 验口令 →
// 建会话 → 发 cookie」和「守卫：未登录跳登录页、POST 必须带 CSRF」。
// 守卫包在 `veb.App.dispatch` 外面，所以 handler 里不用再重复这两件事。
module app

import auth
import json
import net.http
import orm
import sqlite
import strings
import time
import tmpl
import veb

// admin_user 是种子管理员的名字；密码由 `-admin-pass` 给，只在用户表为空时生效。
const admin_user = 'admin'

// cookie_name 会话 cookie 名；`session_ttl_sec` 8 小时。
pub const cookie_name = 'vlang_sid'
pub const session_ttl_sec = 28800

// users_model 是用户表：name 唯一、hash 存 `vlib/auth` 的格式串。
pub fn users_model() orm.Model {
	mut m := orm.new_model('users')
	m.add_pk()
	m.add_text_unique('name')
	m.add_text_required('hash')
	m.add_int('created_ms')
	return m
}

// seed_admin 在用户表为空时建管理员。返回 (是否新建, 错误文本)。
pub fn seed_admin(d sqlite.Db, pass string) (bool, string) {
	m := users_model()
	cnt, cerr := orm.count(d, m)
	if cerr != '' {
		return false, cerr
	}
	if cnt > 0 {
		return false, ''
	}
	if !auth.password_ok(pass) {
		return false, auth.fill(auth.msg_password_weak, 'min', '${auth.min_password_len}')
	}
	mut r := orm.new_row()
	r.set_text('name', admin_user)
	r.set_text('hash', auth.hash_password(pass))
	r.set_int('created_ms', int(time.unix()))
	_id, ierr := orm.insert(d, m, r)
	if ierr != '' {
		return false, ierr
	}
	return true, ''
}

// open_sessions 用同一个 Db 建会话表，返回会话门面（表已存在就是空操作）。
pub fn open_sessions(d sqlite.Db) auth.Sessions {
	s := auth.new_sessions(d, i64(session_ttl_sec) * 1000)
	s.init()
	return s
}

// find_user 按名字取用户；`found` 为假时返回空行。
fn find_user(d sqlite.Db, name string) (orm.Row, bool, string) {
	rows, err := orm.find_eq_text(d, users_model(), 'name', name)
	if err != '' {
		return orm.new_row(), false, err
	}
	if rows.len == 0 {
		return orm.new_row(), false, ''
	}
	return rows[0], true, ''
}

// login_page 登录表单。登录失败时带上错误文案与 401。
pub fn login_page(store Store, err string) fn (veb.Ctx) http.Response {
	cn := cookie_name
	return fn [store, err, cn] (c veb.Ctx) http.Response {
		html, terr := tmpl.render_layout(store.pages, 'layout', 'login', login_value(err))
		if terr != '' {
			return c.status(500, terr)
		}
		mut r := c.html(html)
		if err != '' {
			r.status = 401
			r.reason = http.status_text(401)
		}
		r = auth.no_store(r)
		return r
	}
}

// login_submit 校验口令 → 建会话 → Set-Cookie → 302 回首页。
pub fn login_submit(store Store) fn (veb.Ctx) http.Response {
	bad := msg_login_bad
	broken := msg_login_store
	cn := cookie_name
	ttl := session_ttl_sec
	return fn [store, bad, broken, cn, ttl] (c veb.Ctx) http.Response {
		name := strings.trim_space(c.req.form_param('name'))
		pass := c.req.form_param('pass')
		row, found, ferr := find_user(store.db, name)
		if ferr != '' {
			return c.status(500, ferr)
		}
		mut ok := false
		if found {
			ok = auth.verify_password(pass, row.text('hash'))
		}
		if !ok {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'login', login_value(bad))
			if terr != '' {
				return c.status(500, terr)
			}
			mut r := c.html(html)
			r.status = 401
			r.reason = http.status_text(401)
			r = auth.no_store(r)
			return r
		}
		id := store.sess.create(name)
		if id == '' {
			return c.status(500, broken)
		}
		mut r := c.redirect('/')
		r = auth.with_cookie(r, auth.session_cookie(cn, id, ttl, false))
		r = auth.no_store(r)
		return r
	}
}

// logout_submit 销毁会话并清 cookie。POST + CSRF，由守卫先校验。
pub fn logout_submit(store Store) fn (veb.Ctx) http.Response {
	cn := cookie_name
	return fn [store, cn] (c veb.Ctx) http.Response {
		sess, _ok := auth.from_request(store.sess, c.req, cn)
		if sess.id != '' {
			store.sess.destroy(sess.id)
		}
		mut r := c.redirect('/login')
		r = auth.with_cookie(r, auth.clear_cookie(cn))
		r = auth.no_store(r)
		return r
	}
}

// Guard 是服务入口：先判登录/CSRF，再交给 veb 路由，最后统一补安全头。
// 这样每个 handler 都不用关心「没登录」和「安全头」两件事。
//
// 为什么是 struct 而不是函数值：`net.http.Handler` 是 interface（`handle(req)`），
// 不是函数类型；函数值实现不了 interface，只能包一层结构体。
pub struct Guard {
pub mut:
	app    veb.App
	sess   auth.Sessions
	cookie string
}

pub fn new_guard(a veb.App, sess auth.Sessions, cookie string) Guard {
	mut g := Guard{}
	g.app = a
	g.sess = sess
	g.cookie = cookie
	return g
}

pub fn (g Guard) handle(req http.Request) http.Response {
	mut r := dispatch_guarded(g.app, g.sess, g.cookie, req)
	r = auth.security_headers(r, false)
	return r
}

// dispatch_guarded 的放行规则：健康检查、登录页、静态资源不需要会话；
// 其余路径要有效会话；POST 还要 CSRF 令牌（头或表单字段）。
fn dispatch_guarded(a veb.App, sess auth.Sessions, cookie string, req http.Request) http.Response {
	method := strings.to_upper(req.method)
	path := http.path_of(req.url)
	mut open := false
	if path == '/healthz' || path == '/login' {
		open = true
	}
	if path == '/static' || path.starts_with('/static/') {
		open = true
	}
	if open {
		return a.dispatch(req)
	}
	s, ok := auth.from_request(sess, req, cookie)
	if !ok {
		mut r := http.Response{}
		r.redirect('/login')
		return r
	}
	if method == 'POST' {
		if !auth.csrf_ok(s.csrf, auth.csrf_of(req)) {
			mut r := http.Response{}
			r.status = 403
			r.reason = http.status_text(403)
			r.body = msg_csrf_failed
			r.set_header('Content-Type', 'text/plain; charset=utf-8')
			return r
		}
	}
	return a.dispatch(req)
}

// current_user 给页面取「当前登录名」；没有会话给空串。
pub fn current_user(store Store, c veb.Ctx) string {
	cn := cookie_name
	sess, ok := auth.from_request(store.sess, c.req, cn)
	if !ok {
		return ''
	}
	return sess.user
}

// current_csrf 给表单取 CSRF 令牌（写进隐藏字段）。
pub fn current_csrf(store Store, c veb.Ctx) string {
	cn := cookie_name
	sess, ok := auth.from_request(store.sess, c.req, cn)
	if !ok {
		return ''
	}
	return sess.csrf
}

// login_value 是登录页的数据：布局要的 user/csrf 为空，另有错误文案。
pub fn login_value(err string) json.Value {
	mut v := json.empty_object()
	v.set('title', json.of_string(msg_title_login))
	v.set('user', json.of_string(''))
	v.set('has_user', json.of_bool(false))
	v.set('csrf', json.of_string(''))
	v.set('has_error', json.of_bool(err != ''))
	v.set('error', json.of_string(err))
	return v
}
