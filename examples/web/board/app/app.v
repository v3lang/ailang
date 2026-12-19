// vlang-board 的骨架：三张表的模型、迁移、种子、模板与文案装载。
//
// 拆成模块是为了两个入口共用同一套代码：
//   - `../main.v`            真起服务（flag 解析 + 跑 HTTP）
//   - `../selftest/main.v`   脱网 E2E（同一套路由，走真 socket 跑注册/发文/评论/删除）
module app

import auth
import i18n
import orm
import os
import sqlite
import time
import tmpl

// 表名、每页条数、支持的语言：改这里一处，内部引用都走这些常量。
pub const table_posts = 'posts'
pub const table_comments = 'comments'
pub const table_users = 'users'
pub const page_size = 5
pub const admin_user = 'admin'

// Store 是每个处理函数都要的共享状态。按值捕获即可：里面的数组与句柄都是引用，
// 拷贝出来的只是同一份数据的入口。
pub struct Store {
pub mut:
	db       sqlite.Db
	posts    orm.Model
	comments orm.Model
	users    orm.Model
	pages    tmpl.Set
	cat      i18n.Catalog
	langs    []string
	sess     auth.Sessions
}

// posts_model 是文章表：标题必填，正文与作者可空，两个时间戳都是毫秒。
pub fn posts_model() orm.Model {
	mut m := orm.new_model(table_posts)
	m.add_pk()
	m.add_text_required('title')
	m.add_text('body')
	m.add_text('author')
	m.add_int('created_ms')
	m.add_int('updated_ms')
	return m
}

// comments_model 是评论表：`post_id` 是普通整数列（本子集没有外键，级联靠代码）。
pub fn comments_model() orm.Model {
	mut m := orm.new_model(table_comments)
	m.add_pk()
	m.add_int('post_id')
	m.add_text('author')
	m.add_text_required('body')
	m.add_int('created_ms')
	return m
}

// users_model 是用户表：`name` 唯一、`role` 取 `admin`/`user`。
pub fn users_model() orm.Model {
	mut m := orm.new_model(table_users)
	m.add_pk()
	m.add_text_unique('name')
	m.add_text_required('hash')
	m.add_text_default('role', "'user'")
	m.add_int('created_ms')
	return m
}

// search_columns 参与文章搜索的列：标题与正文。
pub fn search_columns() []string {
	return ['title', 'body']
}

// lib_candidates 依次列出候选的 sqlite3 动态库：显式 `-lib`、`V_SQLITE_DLL`、
// 系统路径上的 `sqlite3.dll`、exe 同目录、从 exe 目录向上找到的仓库
// `third/sqlite3/sqlite3.dll`，最后是 cwd 相对的同一路径（从仓库根启动时）。
// 这样无论从仓库根、例子目录、还是把 exe 拷到别处运行，都能找到库。
pub fn lib_candidates(explicit string) []string {
	mut out := []string{}
	if explicit != '' {
		out << explicit
		return out
	}
	env := os.getenv('V_SQLITE_DLL')
	if env != '' {
		out << env
	}
	out << 'sqlite3.dll'
	base := os.dir(os.executable())
	out << os.join_path(base, 'sqlite3.dll')
	root := repo_root(base)
	if root != '' {
		path := os.join_path(root, 'third/sqlite3/sqlite3.dll')
		if !has_text(out, path) {
			out << path
		}
	}
	if !has_text(out, 'third/sqlite3/sqlite3.dll') {
		out << 'third/sqlite3/sqlite3.dll'
	}
	return out
}

// repo_root 从 dir 起向上最多 6 层找带 `vlib/` 与 `third/` 的仓库根（找不到返回空串）。
fn repo_root(dir string) string {
	mut cur := dir
	mut i := 0
	for i < 6 {
		if os.is_dir(os.join_path(cur, 'vlib')) && os.is_dir(os.join_path(cur, 'third')) {
			return cur
		}
		parent := os.dir(cur)
		if parent == '' || parent == cur {
			break
		}
		cur = parent
		i = i + 1
	}
	return ''
}

fn has_text(items []string, want string) bool {
	mut i := 0
	for i < items.len {
		if items[i] == want {
			return true
		}
		i = i + 1
	}
	return false
}

fn list_text(items []string) string {
	mut out := ''
	mut i := 0
	for i < items.len {
		if i > 0 {
			out = out + ', '
		}
		out = out + items[i]
		i = i + 1
	}
	return out
}

// open_db 打开数据库：`lib` 非空就用它，否则按 lib_candidates 的顺序探测，
// 先用内存库确认库能加载，再用它打开 `path`。第二个返回值是给调用方打印的
// 错误（空串表示成功）——「库没找到」和「库找到了但路径打不开」分开报。
pub fn open_db(lib string, path string) (sqlite.Db, string) {
	prepare_db_dir(path)
	cands := lib_candidates(lib)
	mut found := ''
	mut i := 0
	for i < cands.len {
		if sqlite.probe(cands[i]) {
			found = cands[i]
			break
		}
		i = i + 1
	}
	if found == '' {
		return sqlite.Db{}, fill1(msg_no_lib, 'libs', list_text(cands))
	}
	d := sqlite.open_lib(found, path)
	if !d.ok() {
		return d, fill2(msg_no_db, 'path', path, 'why', d.error())
	}
	return d, ''
}

// prepare_db_dir 让 `-db data/board.db` 这种「目录还没建」的写法也能跑：
// 父目录不存在就先建出来；建不出来不在这里报错——后面的 open 会失败，
// 由 open_db 统一报「库能加载但路径打不开」。`:memory:` 与空路径直接跳过。
fn prepare_db_dir(path string) {
	if path == '' || path == ':memory:' {
		return
	}
	parent := os.dir(path)
	if parent == '' || parent == '.' || os.is_dir(parent) {
		return
	}
	os.mkdir_all(parent)
}

// setup 建表、（可选）灌示例内容，并把管理员保证到位。返回 (迁移条数, 错误文本)。
pub fn setup(d sqlite.Db, seed bool, admin_pass string) (int, string) {
	mut mg1 := orm.new_migration(1, 'create users')
	mg1.add(users_model().create_sql())
	mut mg2 := orm.new_migration(2, 'create posts')
	mg2.add(posts_model().create_sql())
	mut mg3 := orm.new_migration(3, 'create comments')
	mg3.add(comments_model().create_sql())
	n, err := orm.migrate(d, [mg1, mg2, mg3])
	if err != '' {
		return 0, err
	}
	_ok, aerr := seed_admin(d, admin_pass)
	if aerr != '' {
		return n, aerr
	}
	if seed {
		cnt, cerr := orm.count(d, posts_model())
		if cerr != '' {
			return n, cerr
		}
		if cnt == 0 {
			serr := seed_rows(d)
			if serr != '' {
				return n, serr
			}
		}
	}
	return n, ''
}

// seed_rows 只在空库时调用：两篇文章（一篇讲路由、一篇讲模板）+ 三条评论，
// 正好让搜索 `router` 与 `模板` 各命中一篇。
fn seed_rows(d sqlite.Db) string {
	pm := posts_model()
	cm := comments_model()
	now := time.unix() * 1000
	titles := ['Why a router in 300 lines', '模板引擎的三个约定']
	bodies := ['veb keeps routing a pure function so it can be unit tested without a socket.', '解析一次、渲染多次；缺键渲染空串；@include 在渲染期查表。']
	mut ids := []int{}
	mut i := 0
	for i < titles.len {
		mut r := orm.new_row()
		r.set_text('title', titles[i])
		r.set_text('body', bodies[i])
		r.set_text('author', admin_user)
		r.set_int('created_ms', int(now - i64((titles.len - i)) * 3600000))
		r.set_int('updated_ms', int(now - i64((titles.len - i)) * 3600000))
		id, ierr := orm.insert(d, pm, r)
		if ierr != '' {
			return ierr
		}
		ids << id
		i = i + 1
	}
	if ids.len == 0 {
		return ''
	}
	bodies2 := ['路由是纯函数这一点很关键。', '那 @raw 呢？', '双语表用 CSV 并排，缺格一眼看见。']
	mut k := 0
	for k < bodies2.len {
		mut c := orm.new_row()
		c.set_int('post_id', ids[k % ids.len])
		c.set_text('author', admin_user)
		c.set_text('body', bodies2[k])
		c.set_int('created_ms', int(now - i64(bodies2.len - k) * 600000))
		_cid, cerr := orm.insert(d, cm, c)
		if cerr != '' {
			return cerr
		}
		k = k + 1
	}
	return ''
}

// load_templates 从 `base/templates` 读七个页面模板。
pub fn load_templates(base string) (tmpl.Set, string) {
	mut set := tmpl.new_set()
	names := ['layout', 'list', 'post', 'editor', 'login', 'register', 'admin']
	mut i := 0
	for i < names.len {
		p := os.join_path(base, 'templates/' + names[i] + '.html')
		e := set.add_file(names[i], p)
		if e != '' {
			return set, e
		}
		i = i + 1
	}
	return set, ''
}

// load_catalog 读 `base/i18n/messages.csv`；`missing()` 非空说明有漏翻的格子，
// 但那不影响运行（`tr` 会按顺序回退）。
pub fn load_catalog(base string) (i18n.Catalog, string) {
	p := os.join_path(base, 'i18n/messages.csv')
	cat, err := i18n.load_file(p)
	if err != '' {
		return cat, fill2(msg_no_catalog, 'path', p, 'why', err)
	}
	return cat, ''
}

// supported_langs 返回界面支持的语言，顺序即切换按钮的顺序。
pub fn supported_langs() []string {
	return ['zh', 'en']
}
