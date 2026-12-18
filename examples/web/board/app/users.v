// 用户、注册、登录、会话与请求守卫。
//
// 分层：哈希与会话表在 `vlib/auth`（可脱网单测）；这里只做「取用户 → 验口令 →
// 建会话 → 发 cookie」、「注册」和「守卫：未登录跳登录页、POST 必须带 CSRF」。
// 守卫包在 `veb.App.dispatch` 外面，handler 里不用重复这两件事。
module app

import auth
import net.http
import orm
import sqlite
import strings
import time
import tmpl
import veb

// cookie_name 会话 cookie 名；`session_ttl_sec` 8 小时。
pub const cookie_name = 'vlang_sid'
pub const session_ttl_sec = 28800

// min_name_len/max_name_len 是用户名的长度边界（字符数按字节算，用户名只允许 ASCII）。
pub const min_name_len = 3
pub const max_name_len = 32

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
	r.set_text('role', 'admin')
	r.set_int('created_ms', int(time.unix() * 1000))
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
fn find_user(store Store, name string) (orm.Row, bool, string) {
	rows, err := orm.find_eq_text(store.db, store.users, 'name', name)
	if err != '' {
		return orm.new_row(), false, err
	}
	if rows.len == 0 {
		return orm.new_row(), false, ''
	}
	return rows[0], true, ''
}

// role_of 返回用户角色（`admin`/`user`）；用户不存在给空串。
pub fn role_of(store Store, name string) string {
	if name == '' {
		return ''
	}
	row, found, _err := find_user(store, name)
	if !found {
		return ''
	}
	return row.text('role')
}

// is_admin 判断当前用户是不是管理员；空用户一律不是。
pub fn is_admin(store Store, name string) bool {
	return role_of(store, name) == 'admin'
}

// can_touch 是内容级权限：管理员可以动任何东西，普通用户只能动自己写的。
pub fn can_touch(store Store, user string, author string) bool {
	if user == '' {
		return false
	}
	if is_admin(store, user) {
		return true
	}
	return user == author
}

// author_post_count 某人的文章数（管理页那一列）。
pub fn author_post_count(store Store, name string) int {
	rows, err := orm.find_eq_text(store.db, store.posts, 'author', name)
	if err != '' {
		return 0
	}
	return rows.len
}

// comment_count 某篇文章的评论数（列表卡片上那个数字）。
pub fn comment_count(store Store, post_id int) int {
	rows, err := orm.find_eq_text(store.db, store.comments, 'post_id', '${post_id}')
	if err != '' {
		return 0
	}
	return rows.len
}

// comments_of 取某篇文章的全部评论（按插入顺序，即时间升序）。
// 本子集不能 `return f()` 直接转发多返回值，先落中间变量。
pub fn comments_of(store Store, post_id int) ([]orm.Row, string) {
	rows, err := orm.find_eq_text(store.db, store.comments, 'post_id', '${post_id}')
	return rows, err
}

// name_ok 用户名只允许 3–32 位字母、数字、下划线。
pub fn name_ok(name string) bool {
	if name.len < min_name_len || name.len > max_name_len {
		return false
	}
	mut i := 0
	for i < name.len {
		c := strings.byte_at(name, i)
		letter := (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
		if !letter && (c < 48 || c > 57) && c != 95 {
			return false
		}
		i = i + 1
	}
	return true
}

// register_user 建用户。成功返回空串，失败返回 i18n 的 **key**（由调用方翻译），
// 这样错误文案不落在代码里。
pub fn register_user(store Store, name string, pass string) string {
	if !name_ok(name) {
		return 'err_name_invalid'
	}
	if !auth.password_ok(pass) {
		return 'err_pass_short'
	}
	_row, found, ferr := find_user(store, name)
	if ferr != '' {
		return 'err_name_taken'
	}
	if found {
		return 'err_name_taken'
	}
	mut r := orm.new_row()
	r.set_text('name', name)
	r.set_text('hash', auth.hash_password(pass))
	r.set_text('role', 'user')
	r.set_int('created_ms', int(time.unix() * 1000))
	_id, ierr := orm.insert(store.db, store.users, r)
	if ierr != '' {
		return 'err_name_taken'
	}
	return ''
}

// all_users 按注册顺序列用户（管理页用）。
pub fn all_users(store Store) ([]orm.Row, string) {
	rows, err := orm.all(store.db, store.users, 'id ASC', 200, 0)
	return rows, err
}

// login_page 登录表单；`err` 非空时页面显示红条并回 401。
pub fn login_page(store Store, err string) fn (veb.Ctx) http.Response {
	return fn [store, err] (c veb.Ctx) http.Response {
		html, terr := tmpl.render_layout(store.pages, 'layout', 'login', login_value(store, c, err))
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
	cn := cookie_name
	ttl := session_ttl_sec
	broken := msg_session_failed
	return fn [store, cn, ttl, broken] (c veb.Ctx) http.Response {
		name := strings.trim_space(c.req.form_param('name'))
		pass := c.req.form_param('pass')
		lang := lang_of(store, c)
		bad := store.cat.tr(lang, 'auth_bad')
		row, found, ferr := find_user(store, name)
		if ferr != '' {
			return c.status(500, ferr)
		}
		mut ok := false
		if found {
			ok = auth.verify_password(pass, row.text('hash'))
		}
		if !ok {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'login', login_value(store, c, bad))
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

// register_page 注册表单。
pub fn register_page(store Store) fn (veb.Ctx) http.Response {
	return fn [store] (c veb.Ctx) http.Response {
		html, terr := tmpl.render_layout(store.pages, 'layout', 'register', register_value(store, c, '', ''))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// register_submit 校验 → 建用户 → 直接建会话登录 → 302 回首页。
// 校验失败回 422 并把已填的用户名还回去。
pub fn register_submit(store Store) fn (veb.Ctx) http.Response {
	cn := cookie_name
	ttl := session_ttl_sec
	broken := msg_session_failed
	return fn [store, cn, ttl, broken] (c veb.Ctx) http.Response {
		name := strings.trim_space(c.req.form_param('name'))
		pass := c.req.form_param('pass')
		lang := lang_of(store, c)
		key := register_user(store, name, pass)
		if key != '' {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'register', register_value(store, c, store.cat.tr(lang, key), name))
			if terr != '' {
				return c.status(500, terr)
			}
			return c.status(422, html)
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

// Guard 是服务入口：先判登录/CSRF，再交给 veb 路由，最后补语言 cookie 与安全头。
//
// 为什么是 struct 而不是函数值：`net.http.Handler` 是 interface（`handle(req)`），
// 函数值实现不了 interface，只能包一层结构体。
pub struct Guard {
pub mut:
	app    veb.App
	sess   auth.Sessions
	cookie string
	langs  []string
}

pub fn new_guard(a veb.App, sess auth.Sessions, cookie string, langs []string) Guard {
	mut g := Guard{}
	g.app = a
	g.sess = sess
	g.cookie = cookie
	g.langs = langs
	return g
}

pub fn (g Guard) handle(req http.Request) http.Response {
	mut r := dispatch_guarded(g, req)
	lk := lang_cookie_value(req.url, g.langs)
	if lk != '' {
		r = auth.with_cookie(r, lk)
	}
	r = auth.security_headers(r, false)
	return r
}

// dispatch_guarded 的放行规则：健康检查、登录页、注册页、静态资源不需要会话；
// 其余路径要有效会话；POST 还要 CSRF 令牌（头或表单字段）。
fn dispatch_guarded(g Guard, req http.Request) http.Response {
	method := strings.to_upper(req.method)
	path := http.path_of(req.url)
	mut open := false
	if path == '/healthz' || path == '/login' || path == '/register' {
		open = true
	}
	if path == '/static' || strings.starts_with(path, '/static/') {
		open = true
	}
	if open {
		return g.app.dispatch(req)
	}
	s, ok := auth.from_request(g.sess, req, g.cookie)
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
	return g.app.dispatch(req)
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
