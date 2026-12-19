// Web 版通讯录的骨架：模型、迁移、模板装载、路由装配。
//
// 拆成模块是为了让两个入口共用同一套代码：
//   - `../main.v`            —— 真起服务（flag 解析 + 跑 HTTP）
//   - `../selftest/main.v`   —— 脱网 E2E（同一套路由，走真 socket 跑一遍增删改查）
module app

import auth
import orm
import os
import sqlite
import tmpl

// 表名与每页条数：改这里一处即可（内部引用都走这两个常量）。
const table = 'contacts'
const page_size = 5

// Store 是每个处理函数都要用到的共享状态：数据库、模型、解析好的模板、会话表。
pub struct Store {
pub mut:
	db    sqlite.Db
	model orm.Model
	pages tmpl.Set
	sess  auth.Sessions
}

// search_columns 参与模糊搜索的列。
pub fn search_columns() []string {
	return ['name', 'phone', 'email']
}

// model 是通讯录的表结构：列顺序即 schema 顺序。
pub fn model() orm.Model {
	mut m := orm.new_model(table)
	m.add_pk()
	m.add_text_required('name')
	m.add_text('phone')
	m.add_text('email')
	m.add_text('note')
	return m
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

// prepare_db_dir 让 `-db data/contacts.db` 这种「目录还没建」的写法也能跑：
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

// setup 建表并（可选）灌示例数据。返回 (应用的迁移条数, 错误文本)；
// 迁移走 `orm.migrate`，重复调用是空操作。`admin_pass` 只在用户表为空时使用。
pub fn setup(d sqlite.Db, seed bool, admin_pass string) (int, string) {
	m := model()
	mut mg := orm.new_migration(1, 'create contacts')
	mg.add(m.create_sql())
	mut mg2 := orm.new_migration(2, 'create users')
	mg2.add(users_model().create_sql())
	n, err := orm.migrate(d, [mg, mg2])
	if err != '' {
		return 0, err
	}
	_created, aerr := seed_admin(d, admin_pass)
	if aerr != '' {
		return n, aerr
	}
	if seed {
		cnt, cerr := orm.count(d, m)
		if cerr != '' {
			return n, cerr
		}
		if cnt == 0 {
			seed_rows(d, m)
		}
	}
	return n, ''
}

// seed_rows 只在空库时调用：三家老牌计算机先驱，正好三种搜索路径各命中一次。
fn seed_rows(d sqlite.Db, m orm.Model) {
	names := ['Ada Lovelace', 'Grace Hopper', 'Alan Turing']
	phones := ['555-0101', '555-0102', '555-0103']
	emails := ['ada@example.com', 'grace@example.com', 'alan@example.com']
	notes := ['第一位程序员', 'COBOL 与编译器', '图灵机']
	mut i := 0
	for i < names.len {
		mut r := orm.new_row()
		r.set_text('name', names[i])
		r.set_text('phone', phones[i])
		r.set_text('email', emails[i])
		r.set_text('note', notes[i])
		_id, _err := orm.insert(d, m, r)
		i = i + 1
	}
}

// load_templates 从 `base/templates` 读四个页面模板，返回 (模板集, 错误文本)。
pub fn load_templates(base string) (tmpl.Set, string) {
	mut set := tmpl.new_set()
	names := ['layout', 'list', 'form', 'login']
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
