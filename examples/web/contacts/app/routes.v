// 路由装配与处理函数。
//
// 处理函数一律写成「返回闭包的工厂」：`Store` 按值捕获（里面是 SQLite 句柄和
// 解析好的模板树，按值拷贝就是共享同一份），这样不需要全局变量。
// 两条本子集的硬规矩：
//   1. 闭包里不能直接引用模块级 `const`，先落成本地变量再写进捕获列表；
//   2. 返回值用裸函数类型 `fn (veb.Ctx) http.Response`，不用 `veb.Handler` 别名。
module app

import flag
import net.http
import orm
import os
import static
import strings
import tmpl
import veb

// build 装配全部路由：登录、页面、表单、健康检查、静态资源。
pub fn build(store Store, base string) veb.App {
	mut a := veb.new_app()
	cols := search_columns()
	ps := page_size
	site := static.new_site(os.join_path(base, 'public'), '/static')

	a.get('/login', login_page(store, ''))
	a.post('/login', login_submit(store))
	a.post('/logout', logout_submit(store))
	a.get('/', list_handler(store, cols, ps))
	a.get('/contacts/new', new_handler(store))
	a.post('/contacts', create_handler(store))
	a.get('/contacts/:id/edit', edit_handler(store))
	a.post('/contacts/:id', update_handler(store))
	a.post('/contacts/:id/delete', delete_handler(store))
	a.get('/healthz', health_handler())
	a.get('/static/*rest', static.handler(site))
	return a
}

// health_handler 给探活用，不碰数据库。
fn health_handler() fn (veb.Ctx) http.Response {
	return fn (c veb.Ctx) http.Response {
		return c.text('ok')
	}
}

// list_handler 列表页：搜索（`?q=`）+ 分页（`?page=`）。
fn list_handler(store Store, cols []string, ps int) fn (veb.Ctx) http.Response {
	return fn [store, cols, ps] (c veb.Ctx) http.Response {
		q := strings.trim_space(url_decode(c.query_param('q')))
		page := page_of(c.query_param('page'))
		rows, rerr := orm.search_page(store.db, store.model, cols, q, ps, (page - 1) * ps)
		if rerr != '' {
			return c.status(500, rerr)
		}
		total, cerr := orm.count_search(store.db, store.model, cols, q)
		if cerr != '' {
			return c.status(500, cerr)
		}
		pages := page_count(total, ps)
		user := current_user(store, c)
		token := current_csrf(store, c)
		html, terr := tmpl.render_layout(store.pages, 'layout', 'list', list_value(rows, q, page, pages, total, user, token))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// new_handler 新建表单。
fn new_handler(store Store) fn (veb.Ctx) http.Response {
	head := msg_title_new
	act := '/contacts'
	btn := msg_button_save
	return fn [store, head, act, btn] (c veb.Ctx) http.Response {
		blank := orm.new_row()
		user := current_user(store, c)
		token := current_csrf(store, c)
		html, terr := tmpl.render_layout(store.pages, 'layout', 'form', form_value(blank, 0, head, act, btn, '', user, token))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// create_handler 收表单 → 校验 → 插入 → 回列表。
fn create_handler(store Store) fn (veb.Ctx) http.Response {
	head := msg_title_new
	act := '/contacts'
	btn := msg_button_save
	need := msg_name_required
	return fn [store, head, act, btn, need] (c veb.Ctx) http.Response {
		row := row_of_form(c)
		user := current_user(store, c)
		token := current_csrf(store, c)
		if row.text('name') == '' {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'form', form_value(row, 0, head, act, btn, need, user, token))
			if terr != '' {
				return c.status(500, terr)
			}
			return c.status(422, html)
		}
		_id, ierr := orm.insert(store.db, store.model, row)
		if ierr != '' {
			return c.status(500, ierr)
		}
		return c.redirect('/')
	}
}

// edit_handler 编辑表单：先把行读出来填进 value。
fn edit_handler(store Store) fn (veb.Ctx) http.Response {
	head := msg_title_edit
	btn := msg_button_save
	bad := msg_bad_id
	missing := msg_no_contact
	return fn [store, head, btn, bad, missing] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row, found, ferr := orm.find(store.db, store.model, id)
		if ferr != '' {
			return c.status(500, ferr)
		}
		if !found {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		user := current_user(store, c)
		token := current_csrf(store, c)
		html, terr := tmpl.render_layout(store.pages, 'layout', 'form', form_value(row, id, head, '/contacts/' + '${id}', btn, '', user, token))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}

// update_handler 保存编辑：一行都没改到（id 不存在）按 404 处理。
fn update_handler(store Store) fn (veb.Ctx) http.Response {
	head := msg_title_edit
	btn := msg_button_save
	need := msg_name_required
	bad := msg_bad_id
	missing := msg_no_contact
	return fn [store, head, btn, need, bad, missing] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		row := row_of_form(c)
		user := current_user(store, c)
		token := current_csrf(store, c)
		if row.text('name') == '' {
			html, terr := tmpl.render_layout(store.pages, 'layout', 'form', form_value(row, id, head, '/contacts/' + '${id}', btn, need, user, token))
			if terr != '' {
				return c.status(500, terr)
			}
			return c.status(422, html)
		}
		ok2, uerr := orm.update(store.db, store.model, row, id)
		if uerr != '' {
			return c.status(500, uerr)
		}
		if !ok2 {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		return c.redirect('/')
	}
}

// delete_handler 删除后回到列表。
fn delete_handler(store Store) fn (veb.Ctx) http.Response {
	bad := msg_bad_id
	missing := msg_no_contact
	return fn [store, bad, missing] (c veb.Ctx) http.Response {
		id, ok := parse_id(c.param('id'))
		if !ok {
			return c.status(400, fill1(bad, 'id', c.param('id')))
		}
		ok2, derr := orm.delete(store.db, store.model, id)
		if derr != '' {
			return c.status(500, derr)
		}
		if !ok2 {
			return c.status(404, fill1(missing, 'id', '${id}'))
		}
		return c.redirect('/')
	}
}

// row_of_form 表单正文 → 行。四个字段都写，空串就是空串（不是 NULL）。
fn row_of_form(c veb.Ctx) orm.Row {
	mut r := orm.new_row()
	r.set_text('name', strings.trim_space(c.req.form_param('name')))
	r.set_text('phone', strings.trim_space(c.req.form_param('phone')))
	r.set_text('email', strings.trim_space(c.req.form_param('email')))
	r.set_text('note', strings.trim_space(c.req.form_param('note')))
	return r
}

// parse_id 把路径里的 `:id` 转成整数；只接受纯数字且大于 0。
fn parse_id(raw string) (int, bool) {
	n, ok := flag.parse_int(raw)
	if !ok || n < 1 {
		return 0, false
	}
	return n, true
}
