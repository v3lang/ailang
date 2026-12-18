// 路由装配。顺序有讲究：`/posts/new` 必须排在 `/posts/:id` 之前，否则会被参数路由吃掉。
module app

import net.http
import os
import static
import veb

// build 装配全部路由：首页、文章增删改查、评论、登录注册、管理页、健康检查、静态资源。
pub fn build(store Store, base string) veb.App {
	mut a := veb.new_app()
	site := static.new_site(os.join_path(base, 'public'), '/static')

	a.get('/login', login_page(store, ''))
	a.post('/login', login_submit(store))
	a.get('/register', register_page(store))
	a.post('/register', register_submit(store))
	a.post('/logout', logout_submit(store))

	a.get('/', list_handler(store))
	a.get('/posts/new', new_handler(store))
	a.post('/posts', create_handler(store))
	a.get('/posts/:id', detail_handler(store))
	a.get('/posts/:id/edit', edit_handler(store))
	a.post('/posts/:id', update_handler(store))
	a.post('/posts/:id/delete', delete_handler(store))
	a.post('/posts/:id/comments', comment_create_handler(store))
	a.post('/comments/:id/delete', comment_delete_handler(store))

	a.get('/admin', admin_handler(store))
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
