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

// open_db 打开数据库：`lib` 非空就用它，否则先试系统路径上的 `sqlite3.dll`，
// 再退回仓库自带的 `third/sqlite3/sqlite3.dll`（与测试里的解析顺序一致）。
pub fn open_db(lib string, path string) sqlite.Db {
	if lib != '' {
		return sqlite.open_lib(lib, path)
	}
	probe := sqlite.open_lib('sqlite3.dll', path)
	if probe.ok() {
		return probe
	}
	return sqlite.open_lib('third/sqlite3/sqlite3.dll', path)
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
