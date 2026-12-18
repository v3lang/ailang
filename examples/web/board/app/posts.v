// 文章与评论的处理器：列表、详情、新建、编辑、删除、评论增删。
//
// 处理函数一律写成「返回闭包的工厂」：`Store` 按值捕获（里面的句柄与模板树都是
// 引用，拷贝就是共享同一份），这样不需要全局变量。两条本子集的硬规矩：
//   1. 闭包里不能直接引用模块级 `const`，先落成本地变量再写进捕获列表；
//   2. 返回值写裸函数类型 `fn (veb.Ctx) http.Response`，不用 `veb.Handler` 别名。
module app

import flag
import net.http
import orm
import strings
import time
import tmpl
import veb

// list_handler 首页：搜索（`?q=`）+ 分页（`?page=`）。
fn list_handler(store Store) fn (veb.Ctx) http.Response {
	cols := search_columns()
	ps := page_size
	return fn [store, cols, ps] (c veb.Ctx) http.Response {
		q := strings.trim_space(url_decode(c.query_param('q')))
		page := page_of(c.query_param('page'))
		rows, rerr := orm.search_page(store.db, store.posts, cols, q, ps, (page - 1) * ps)
		if rerr != '' {
			return c.status(500, rerr)
		}
		total, cerr := orm.count_search(store.db, store.posts, cols, q)
		if cerr != '' {
			return c.status(500, cerr)
		}
		pages := page_count(total, ps)
		html, terr := tmpl.render_layout(store.pages, 'layout', 'list', list_value(store, c, rows, q, page, pages, total))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// detail_handler 文章详情：正文 + 评论列表 + 评论文本框。
fn detail_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_post
	return fn [store, bad, missing] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row, found, ferr := orm.find(store.db, store.posts, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		comments, cerr := comments_of(store, id)
		if cerr != '' {
			return c.status(500, cerr)
		}
		user := current_user(store, c)
		editable := can_touch(store, user, row.text('author'))
		html, terr := tmpl.render_layout(store.pages, 'layout', 'post', post_value(store, c, row, comments, editable))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// new_handler 新建文章的表单。
fn new_handler(store Store) fn (veb.Ctx) http.Response {
	return fn [store] (c veb.Ctx) http.Response {
		lang := lang_of(store, c)
		head := store.cat.tr(lang, 'post_new')
		btn := store.cat.tr(lang, 'post_save')
		blank := orm.new_row()
		html, terr := tmpl.render_layout(store.pages, 'layout', 'editor', editor_value(store, c, blank, 0, head, '/posts', btn, ''))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// create_handler 收表单 → 校验 → 插入 → 跳到详情页。
fn create_handler(store Store) fn (veb.Ctx) http.Response {
	return fn [store] (c veb.Ctx) http.Response {
		lang := lang_of(store, c)
		head := store.cat.tr(lang, 'post_new')
		btn := store.cat.tr(lang, 'post_save')
		row := row_of_form(c)
		err := check_row(store, lang, row)
		if err != '' {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'editor', editor_value(store, c, row, 0, head, '/posts', btn, err))
			if terr != '' {
				return c.status(500, terr)
			}
			return c.status(422, html)
		}
		now := int(time.unix() * 1000)
		mut row2 := row
		row2.set_text('author', current_user(store, c))
		row2.set_int('created_ms', now)
		row2.set_int('updated_ms', now)
		id, ierr := orm.insert(store.db, store.posts, row2)
		if ierr != '' {
			return c.status(500, ierr)
		}
		return c.redirect('/posts/' + '${id}')
	}
}

// edit_handler 编辑表单：先把行读出来回填；只有作者或管理员能进。
fn edit_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_post
	forbidden := msg_forbidden
	return fn [store, bad, missing, forbidden] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row, found, ferr := orm.find(store.db, store.posts, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		user := current_user(store, c)
		lang := lang_of(store, c)
		if !can_touch(store, user, row.text('author')) {
			return c.status(403, store.cat.tr(lang, 'err_forbidden'))
		}
		head := store.cat.tr(lang, 'post_edit')
		btn := store.cat.tr(lang, 'post_save')
		html, terr := tmpl.render_layout(store.pages, 'layout', 'editor', editor_value(store, c, row, id, head, '/posts/' + '${id}', btn, ''))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// update_handler 保存编辑；一行都没改到（id 不存在）按 404 处理。
fn update_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_post
	forbidden := msg_forbidden
	return fn [store, bad, missing, forbidden] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		old, found, ferr := orm.find(store.db, store.posts, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		user := current_user(store, c)
		lang := lang_of(store, c)
		if !can_touch(store, user, old.text('author')) {
			return c.status(403, store.cat.tr(lang, 'err_forbidden'))
		}
		head := store.cat.tr(lang, 'post_edit')
		btn := store.cat.tr(lang, 'post_save')
		row := row_of_form(c)
		err := check_row(store, lang, row)
		if err != '' {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'editor', editor_value(store, c, row, id, head, '/posts/' + '${id}', btn, err))
			if terr != '' {
				return c.status(500, terr)
			}
			return c.status(422, html)
		}
		mut row2 := row
		row2.set_int('updated_ms', int(time.unix() * 1000))
		_ok, uerr := orm.update(store.db, store.posts, row2, id)
		if uerr != '' {
			return c.status(500, uerr)
		}
		return c.redirect('/posts/' + '${id}')
	}
}

// delete_handler 删文章（连同评论）后回列表；作者或管理员才能删。
fn delete_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_post
	forbidden := msg_forbidden
	return fn [store, bad, missing, forbidden] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row, found, ferr := orm.find(store.db, store.posts, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		user := current_user(store, c)
		lang := lang_of(store, c)
		if !can_touch(store, user, row.text('author')) {
			return c.status(403, store.cat.tr(lang, 'err_forbidden'))
		}
		comments, cerr := comments_of(store, id)
		if cerr != '' {
			return c.status(500, cerr)
		}
		mut i := 0
		for i < comments.len {
			_dok, derr := orm.delete(store.db, store.comments, comments[i].id())
			if derr != '' {
				return c.status(500, derr)
			}
			i = i + 1
		}
		_ok2, perr := orm.delete(store.db, store.posts, id)
		if perr != '' {
			return c.status(500, perr)
		}
		return c.redirect('/')
	}
}

// comment_create_handler 发表评论：正文必填，作者取当前登录名。
fn comment_create_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_post
	return fn [store, bad, missing] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		_row, found, ferr := orm.find(store.db, store.posts, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		body := strings.trim_space(c.req.form_param('body'))
		if body == '' {
			lang := lang_of(store, c)
			return c.status(422, store.cat.tr(lang, 'err_body_required'))
		}
		mut r := orm.new_row()
		r.set_int('post_id', id)
		r.set_text('author', current_user(store, c))
		r.set_text('body', body)
		r.set_int('created_ms', int(time.unix() * 1000))
		_cid, ierr := orm.insert(store.db, store.comments, r)
		if ierr != '' {
			return c.status(500, ierr)
		}
		return c.redirect('/posts/' + '${id}')
	}
}

// comment_delete_handler 删评论后回到所属文章；作者本人或管理员能删。
fn comment_delete_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_comment
	forbidden := msg_forbidden
	return fn [store, bad, missing, forbidden] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row, found, ferr := orm.find(store.db, store.comments, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		user := current_user(store, c)
		lang := lang_of(store, c)
		if !can_touch(store, user, row.text('author')) {
			return c.status(403, store.cat.tr(lang, 'err_forbidden'))
		}
		post_id := row.int('post_id')
		_dok, derr := orm.delete(store.db, store.comments, id)
		if derr != '' {
			return c.status(500, derr)
		}
		return c.redirect('/posts/' + '${post_id}')
	}
}

// row_of_form 表单正文 → 行；只写表单里有的三列，时间戳由调用方补。
fn row_of_form(c veb.Ctx) orm.Row {
	mut r := orm.new_row()
	r.set_text('title', strings.trim_space(c.req.form_param('title')))
	r.set_text('body', strings.trim_space(c.req.form_param('body')))
	return r
}

// check_row 表单校验，返回已翻译的错误文案（空串表示通过）。
fn check_row(store Store, lang string, row orm.Row) string {
	if row.text('title') == '' {
		return store.cat.tr(lang, 'err_title_required')
	}
	if row.text('body') == '' {
		return store.cat.tr(lang, 'err_body_required')
	}
	return ''
}

// parse_id 把路径里的 `:id` 转成整数；只接受纯数字且大于 0。
pub fn parse_id(raw string) (int, bool) {
	n, ok := flag.parse_int(raw)
	if !ok || n < 1 {
		return 0, false
	}
	return n, true
}
