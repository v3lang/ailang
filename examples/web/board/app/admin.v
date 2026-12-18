// 管理页：用户清单（角色、注册时间、文章数）、内容统计、最近文章与删除入口。
//
// 只有 `role = admin` 的用户能进；普通用户拿 403 和一句已翻译的提示。
module app

import net.http
import orm
import tmpl
import veb

// admin_handler 渲染管理页。
fn admin_handler(store Store) fn (veb.Ctx) http.Response {
	return fn [store] (c veb.Ctx) http.Response {
		user := current_user(store, c)
		lang := lang_of(store, c)
		if !is_admin(store, user) {
			return c.status(403, store.cat.tr(lang, 'admin_deny'))
		}
		users, uerr := all_users(store)
		if uerr != '' {
			return c.status(500, uerr)
		}
		posts, perr := orm.count(store.db, store.posts)
		if perr != '' {
			return c.status(500, perr)
		}
		comments, cerr := orm.count(store.db, store.comments)
		if cerr != '' {
			return c.status(500, cerr)
		}
		recent, rerr := orm.all(store.db, store.posts, 'id DESC', 5, 0)
		if rerr != '' {
			return c.status(500, rerr)
		}
		html, terr := tmpl.render_layout(store.pages, 'layout', 'admin', admin_value(store, c, users, posts, comments, recent))
		if terr != '' {
			return c.status(500, terr)
		}
		return c.html(html)
	}
}
