// 迁移与连接池（`orm` 的一部分，P5 第五项）。
module orm

import sqlite
import sync
import time

// 一条迁移：版本号 + 名字 + 若干条 DDL/DML。版本号必须唯一且递增。
pub struct Migration {
pub mut:
	version int
	name    string
	sql     []string
}

pub fn new_migration(version int, name string) Migration {
	mut m := Migration{}
	m.version = version
	m.name = name
	return m
}

pub fn (mut m Migration) add(sql string) {
	m.sql << sql
}

// 记录已应用版本的元表。
const migrations_table = 'CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at INTEGER NOT NULL)'

// schema_version 是已应用的最大版本号（没有给 0）。
pub fn schema_version(db sqlite.Db) int {
	if !db.exec(migrations_table) {
		return 0
	}
	return db.query_int('SELECT coalesce(max(version), 0) FROM schema_migrations')
}

// applied_versions 列出所有已应用版本，方便和代码里的迁移表对账。
pub fn applied_versions(db sqlite.Db) []int {
	mut out := []int{}
	if !db.exec(migrations_table) {
		return out
	}
	st := db.prepare('SELECT version FROM schema_migrations ORDER BY version')
	if !st.ok() {
		return out
	}
	for {
		rc := st.step()
		if rc != sqlite.step_row {
			break
		}
		out << st.col_int(0)
	}
	st.finalize()
	return out
}

// migrate 按顺序应用所有比当前版本新的迁移，每条在自己的事务里；
// 失败即回滚并停在该条，返回 (已应用条数, 错误文本)。
//
// `list` 不排序，调用方给什么顺序就按什么顺序跑（常规写法是版本号升序）。
pub fn migrate(db sqlite.Db, list []Migration) (int, string) {
	cur := schema_version(db)
	mut applied := 0
	mut i := 0
	for i < list.len {
		m := list[i]
		if m.version > cur {
			if !begin(db) {
				return applied, db.error()
			}
			mut ok := true
			mut why := ''
			mut k := 0
			for k < m.sql.len {
				if !db.exec(m.sql[k]) {
					ok = false
					why = db.error()
					break
				}
				k = k + 1
			}
			if ok {
				st := db.prepare('INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?)')
				if !st.ok() {
					ok = false
					why = db.error()
				} else {
					st.bind_int(1, m.version)
					st.bind_text(2, m.name)
					st.bind_int(3, int(time.now_ms()))
					rc := st.step()
					st.finalize()
					if rc != sqlite.step_done {
						ok = false
						why = db.error()
					}
				}
			}
			if !ok {
				rollback(db)
				return applied, fill3(msg_migrate_failed, 'version', '${m.version}', 'name', m.name, 'why', why)
			}
			if !commit(db) {
				return applied, db.error()
			}
			applied = applied + 1
		}
		i = i + 1
	}
	return applied, ''
}

// ---- 连接池 ----
//
// SQLite 的一个句柄不能被两个线程同时用，但多开几个句柄（同一条文件）是很正常的：
// 读可以并行、写靠库自己的锁排队。`Pool` 就是一个固定大小的句柄池，
// `acquire()` 拿下标、`release(i)` 还回去，取用期间由调用方保证不跨线程共享。

pub struct Pool {
pub mut:
	path   string
	lib    string
	size   int
	dbs    []sqlite.Db
	free   []bool
	err    string
	closed bool
	mu     sync.Mutex
}

// open_pool 用平台的默认库名打开 `size` 个句柄。
pub fn open_pool(path string, size int) Pool {
	return open_pool_lib('sqlite3.dll', path, size)
}

// open_pool_lib 指定库名（`third/sqlite3/sqlite3.dll` 这类路径也可以）。
pub fn open_pool_lib(lib string, path string, size int) Pool {
	mut p := Pool{}
	p.path = path
	p.lib = lib
	p.size = size
	// 零值 `Mutex` 的句柄是 NULL，锁上去就崩，必须显式建。
	p.mu = sync.new_mutex()
	if size < 1 {
		p.size = 1
	}
	mut i := 0
	for i < p.size {
		d := sqlite.open_lib(lib, path)
		if !d.ok() {
			p.err = fill2(msg_pool_open, 'path', path, 'why', d.error())
			// 已经开好的句柄要收掉，别泄漏。
			mut k := 0
			for k < p.dbs.len {
				p.dbs[k].close()
				k = k + 1
			}
			p.dbs = []sqlite.Db{}
			p.free = []bool{}
			p.closed = true
			p.mu.free()
			return p
		}
		p.dbs << d
		p.free << true
		i = i + 1
	}
	return p
}

pub fn (p Pool) ok() bool {
	return p.err == ''
}

pub fn (p Pool) at(i int) sqlite.Db {
	if i < 0 || i >= p.dbs.len {
		return sqlite.Db{}
	}
	return p.dbs[i]
}

// acquire 取一个空闲句柄的下标；没有空闲给 -1。
pub fn (mut p Pool) acquire() int {
	p.mu.lock()
	mut got := -1
	mut i := 0
	for i < p.free.len {
		if p.free[i] {
			p.free[i] = false
			got = i
			break
		}
		i = i + 1
	}
	p.mu.unlock()
	return got
}

// release 还回句柄。重复归还同一个下标是无害的空操作。
pub fn (mut p Pool) release(i int) {
	if i < 0 || i >= p.free.len {
		return
	}
	p.mu.lock()
	p.free[i] = true
	p.mu.unlock()
}

// free_count 是当前空闲句柄数。
pub fn (p Pool) free_count() int {
	mut n := 0
	mut i := 0
	for i < p.free.len {
		if p.free[i] {
			n = n + 1
		}
		i = i + 1
	}
	return n
}

// with_pool 用一次取用/归还包住一个调用：拿不到句柄就返回 false。
// 注意本子集没有 `mut` 形参，所以这里接收的是 `mut` 句柄池的下标式用法：
// 调用方先 `acquire()`、用完 `release(i)`。
pub fn (mut p Pool) use() int {
	return p.acquire()
}

pub fn (mut p Pool) close_all() {
	if p.closed {
		return
	}
	p.closed = true
	mut i := 0
	for i < p.dbs.len {
		p.dbs[i].close()
		i = i + 1
	}
	p.dbs = []sqlite.Db{}
	p.free = []bool{}
	p.mu.free()
}
