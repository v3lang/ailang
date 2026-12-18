// 模板数据（`json.Value`）与小工具：分页、URL 编解码、正文摘要。
// 模板引擎不认识函数调用，所以页面需要什么，这里先算好塞进一个 JSON 对象。
module app

import flag
import json
import net.http
import orm
import strings
import veb

// 每个页面都要的公共字段（语言、文案表、当前用户、CSRF）由 `chrome()` 装成子对象
// `C`，各页自己 `v.set('C', chrome(store, c))`：本子集没有可变形参，`v.set` 只能对
// 本地 `mut` 变量调用，所以不能把页面对象传进辅助函数里填。

// list_value 是首页列表：文章 + 搜索词 + 分页状态 + 公共字段。
pub fn list_value(store Store, c veb.Ctx, rows []orm.Row, q string, page int, pages int, total int) json.Value {
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(store.cat.tr(lang_of(store, c), 'list_title')))
	v.set('q', json.of_string(q))
	v.set('page', json.of_int(page))
	v.set('pages', json.of_int(pages))
	v.set('total', json.of_int(total))
	v.set('empty', json.of_bool(total == 0))
	v.set('has_rows', json.of_bool(rows.len > 0))
	v.set('has_prev', json.of_bool(page > 1))
	v.set('has_next', json.of_bool(page < pages))
	v.set('prev_url', json.of_string(page_url(q, page - 1)))
	v.set('next_url', json.of_string(page_url(q, page + 1)))
	v.set('total_text', json.of_string(msg_of(store, lang_of(store, c), 'list_total', ['${total}', '${page}', '${pages}'])))
	mut items := json.empty_array()
	mut i := 0
	for i < rows.len {
		items.push(post_card(store, c, rows[i]))
		i = i + 1
	}
	v.set('posts', items)
	return v
}

// post_card 是列表里的一张卡片：摘要 + 作者 + 时间 + 评论数。
fn post_card(store Store, c veb.Ctx, r orm.Row) json.Value {
	lang := lang_of(store, c)
	n := comment_count(store, r.id())
	mut o := json.empty_object()
	o.set('id', json.of_int(r.id()))
	o.set('url', json.of_string('/posts/' + '${r.id()}'))
	o.set('title', json.of_string(r.text('title')))
	o.set('excerpt', json.of_string(cut_text(flatten(r.text('body')), 120)))
	o.set('author', json.of_string(r.text('author')))
	o.set('created', json.of_string(stamp_text(i64(r.int('created_ms')))))
	o.set('comment_count', json.of_int(n))
	o.set('comments_text', json.of_string(msg_of(store, lang, 'list_comments', ['${n}'])))
	return o
}

// post_value 是文章详情：正文 + 评论列表 + 当前用户能做什么。
pub fn post_value(store Store, c veb.Ctx, r orm.Row, comments []orm.Row, can_edit bool) json.Value {
	lang := lang_of(store, c)
	user := current_user(store, c)
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(r.text('title')))
	v.set('id', json.of_int(r.id()))
	v.set('post_title', json.of_string(r.text('title')))
	v.set('body', json.of_string(r.text('body')))
	v.set('author', json.of_string(r.text('author')))
	v.set('created', json.of_string(stamp_text(i64(r.int('created_ms')))))
	v.set('updated', json.of_string(stamp_text(i64(r.int('updated_ms')))))
	v.set('has_updated', json.of_bool(r.int('updated_ms') > r.int('created_ms')))
	v.set('by_text', json.of_string(msg_of(store, lang, 'post_by', [r.text('author'), stamp_text(i64(r.int('created_ms')))])))
	v.set('comment_action', json.of_string('/posts/' + '${r.id()}' + '/comments'))
	v.set('comments_text', json.of_string(msg_of(store, lang, 'post_comments', ['${comments.len}'])))
	v.set('has_comments', json.of_bool(comments.len > 0))
	v.set('has_no_comments', json.of_bool(comments.len == 0))
	v.set('can_edit', json.of_bool(can_edit))
	mut items := json.empty_array()
	mut i := 0
	for i < comments.len {
		cr := comments[i]
		mut o := json.empty_object()
		o.set('id', json.of_int(cr.id()))
		o.set('author', json.of_string(cr.text('author')))
		o.set('body', json.of_string(cr.text('body')))
		o.set('created', json.of_string(stamp_text(i64(cr.int('created_ms')))))
		o.set('can_delete', json.of_bool(can_edit || cr.text('author') == user))
		o.set('by_text', json.of_string(msg_of(store, lang, 'post_comment_by', [cr.text('author'), stamp_text(i64(cr.int('created_ms')))])))
		items.push(o)
		i = i + 1
	}
	v.set('comments', items)
	return v
}

// editor_value 是新建/编辑共用的表单数据；`id` 为 0 表示新建。
pub fn editor_value(store Store, c veb.Ctx, r orm.Row, id int, heading string, action string, button string, err string) json.Value {
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(heading))
	v.set('heading', json.of_string(heading))
	v.set('action', json.of_string(action))
	v.set('button', json.of_string(button))
	v.set('title_text', json.of_string(r.text('title')))
	v.set('body_text', json.of_string(r.text('body')))
	v.set('has_error', json.of_bool(err != ''))
	v.set('error', json.of_string(err))
	return v
}

// login_value 是登录页数据；`err` 非空时页面显示红条与 401。
pub fn login_value(store Store, c veb.Ctx, err string) json.Value {
	lang := lang_of(store, c)
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(store.cat.tr(lang, 'auth_login_title')))
	v.set('has_error', json.of_bool(err != ''))
	v.set('error', json.of_string(err))
	return v
}

// register_value 是注册页数据。
pub fn register_value(store Store, c veb.Ctx, err string, name string) json.Value {
	lang := lang_of(store, c)
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(store.cat.tr(lang, 'auth_register_title')))
	v.set('name_text', json.of_string(name))
	v.set('has_error', json.of_bool(err != ''))
	v.set('error', json.of_string(err))
	return v
}

// admin_value 是管理页数据：用户列表（含每人文章数）、三个总数、最近五篇文章。
pub fn admin_value(store Store, c veb.Ctx, users []orm.Row, posts int, comments int, recent []orm.Row) json.Value {
	lang := lang_of(store, c)
	mut v := json.empty_object()
	v.set('C', chrome(store, c))
	v.set('title', json.of_string(store.cat.tr(lang, 'admin_title')))
	v.set('stats_text', json.of_string(msg_of(store, lang, 'admin_stats', ['${users.len}', '${posts}', '${comments}'])))
	v.set('has_users', json.of_bool(users.len > 0))
	v.set('user_count', json.of_int(users.len))
	v.set('post_count', json.of_int(posts))
	v.set('comment_count', json.of_int(comments))
	mut items := json.empty_array()
	mut i := 0
	for i < users.len {
		ur := users[i]
		name := ur.text('name')
		mut o := json.empty_object()
		o.set('name', json.of_string(name))
		o.set('role', json.of_string(ur.text('role')))
		o.set('role_text', json.of_string(role_text(store, lang, ur.text('role'))))
		o.set('joined', json.of_string(stamp_text(i64(ur.int('created_ms')))))
		o.set('posts', json.of_int(author_post_count(store, name)))
		o.set('is_admin', json.of_bool(ur.text('role') == 'admin'))
		items.push(o)
		i = i + 1
	}
	v.set('users', items)
	mut rows := json.empty_array()
	mut j := 0
	for j < recent.len {
		rr := recent[j]
		mut o := json.empty_object()
		o.set('id', json.of_int(rr.id()))
		o.set('url', json.of_string('/posts/' + '${rr.id()}'))
		o.set('title', json.of_string(rr.text('title')))
		o.set('author', json.of_string(rr.text('author')))
		o.set('created', json.of_string(stamp_text(i64(rr.int('created_ms')))))
		rows.push(o)
		j = j + 1
	}
	v.set('recent', rows)
	v.set('has_recent', json.of_bool(recent.len > 0))
	return v
}

// chrome 返回页面公共字段；模板里写 `@C.user`、`@C.L.nav_home`。
fn chrome(store Store, c veb.Ctx) json.Value {
	lang := lang_of(store, c)
	user := current_user(store, c)
	mut v := json.empty_object()
	v.set('L', labels_value(store, lang))
	v.set('lang', json.of_string(lang))
	v.set('lang_zh_url', json.of_string(lang_url(c, 'zh')))
	v.set('lang_en_url', json.of_string(lang_url(c, 'en')))
	v.set('user', json.of_string(user))
	v.set('has_user', json.of_bool(user != ''))
	v.set('is_anon', json.of_bool(user == ''))
	v.set('is_admin', json.of_bool(is_admin(store, user)))
	v.set('csrf', json.of_string(current_csrf(store, c)))
	return v
}

// role_text 把 `admin`/`user` 翻成当前语言的角色名。
fn role_text(store Store, lang string, role string) string {
	if role == 'admin' {
		return store.cat.tr(lang, 'admin_role_admin')
	}
	return store.cat.tr(lang, 'admin_role_user')
}

// page_of 解析 `?page=`，非法或越界一律当第 1 页。
pub fn page_of(raw string) int {
	n, ok := flag.parse_int(raw)
	if !ok || n < 1 {
		return 1
	}
	return n
}

// page_count 总页数，最少 1 页（空列表也显示「第 1 / 1 页」）。
pub fn page_count(total int, size int) int {
	if total <= 0 || size <= 0 {
		return 1
	}
	n := (total + size - 1) / size
	if n < 1 {
		return 1
	}
	return n
}

// page_url 拼列表页的分页链接；`q` 按 URL 规则编码。
pub fn page_url(q string, page int) string {
	if q == '' {
		return '/?page=' + '${page}'
	}
	return '/?q=' + url_encode(q) + '&page=' + '${page}'
}

// url_encode 只保留 unreserved 字符，其余按 UTF-8 字节写成 `%XX`。
pub fn url_encode(s string) string {
	digits := '0123456789ABCDEF'
	mut b := strings.new_builder(s.len + 8)
	mut i := 0
	for i < s.len {
		ch := strings.byte_at(s, i)
		if (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 45 || ch == 95 || ch == 46 || ch == 126 {
			b.write_string(s[i..i + 1])
		} else {
			hi := (ch / 16) % 16
			lo := ch % 16
			b.write_string('%')
			b.write_string(digits[hi..hi + 1])
			b.write_string(digits[lo..lo + 1])
		}
		i = i + 1
	}
	return b.str()
}

// url_decode 交给 `net.http`：`+` 当空格、`%XX` 按 UTF-8 还原（中文搜索词不会乱码）。
pub fn url_decode(s string) string {
	return http.url_decode(s)
}

// flatten 把正文里的换行压成空格，列表页一行显示。
pub fn flatten(s string) string {
	return strings.trim_space(strings.replace(strings.replace(s, '\r\n', ' '), '\n', ' '))
}

// cut_text 按「字符」截断（不切坏 UTF-8），超出时补省略号。
pub fn cut_text(s string, max_chars int) string {
	if max_chars <= 0 {
		return ''
	}
	mut n := 0
	mut i := 0
	for i < s.len {
		if n >= max_chars {
			break
		}
		ch := strings.byte_at(s, i)
		if ch < 128 {
			i = i + 1
		} else if ch >= 240 {
			i = i + 4
		} else if ch >= 224 {
			i = i + 3
		} else if ch >= 192 {
			i = i + 2
		} else {
			i = i + 1
		}
		n = n + 1
	}
	if i >= s.len {
		return s
	}
	return s[0..i] + '…'
}
