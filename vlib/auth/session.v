// 会话表：`auth_sessions(id, user, csrf, created_ms, expires_ms)`。
//
// 选 SQLite 而不选进程内 map 的三条理由（也是本子集逼出来的）：
//   1. 闭包按值捕获、模块内没有可变全局；把会话放数组字段里，浅拷贝后 push 会让
//      副本与原件的长度/指针分家，写进去的会话另一个 handler 看不见；
//   2. `sqlite.Db` 是 C 句柄，值拷贝仍然指向同一连接，跨闭包安全；
//   3. 重启不丢会话，多进程也能共享（同一文件、WAL 或串行访问）。
//
// 句柄不在本模块打开/关闭：调用方持有 `Db`，这里只发 SQL（与 `orm` 同规矩）。
module auth

import crypto.rand
import net.http
import sqlite
import time

// sessions_table 的建表语句；表名固定，不接受调用方传入（那会变成注入点）。
const sessions_ddl = 'CREATE TABLE IF NOT EXISTS auth_sessions (id TEXT PRIMARY KEY, user TEXT NOT NULL, csrf TEXT NOT NULL, created_ms INTEGER NOT NULL, expires_ms INTEGER NOT NULL)'
const sessions_index = 'CREATE INDEX IF NOT EXISTS auth_sessions_exp ON auth_sessions (expires_ms)'

pub const default_ttl_ms = 86400000

// Session 是一条会话。`csrf` 在登录时生成、整条会话期间不变。
pub struct Session {
pub mut:
	id         string
	user       string
	csrf       string
	created_ms i64
	expires_ms i64
}

// Sessions 是会话表的门面：只存句柄与 TTL，所有方法都是值接收者。
pub struct Sessions {
pub mut:
	db     sqlite.Db
	ttl_ms i64
}

pub fn new_sessions(db sqlite.Db, ttl_ms i64) Sessions {
	mut s := Sessions{}
	s.db = db
	s.ttl_ms = ttl_ms
	if s.ttl_ms < 1000 {
		s.ttl_ms = 1000
	}
	return s
}

// init 建表 + 过期索引；重复调用无害。
pub fn (s Sessions) init() bool {
	if !s.db.ok() {
		return false
	}
	if !s.db.exec(sessions_ddl) {
		return false
	}
	return s.db.exec(sessions_index)
}

// create 新建会话并返回 id（失败返回空串）。id 24 字节、csrf 16 字节随机。
pub fn (s Sessions) create(user string) string {
	if !s.db.ok() {
		return ''
	}
	now := time.now_ms()
	id := rand.hex(24)
	token := rand.hex(16)
	mut st := s.db.prepare('INSERT INTO auth_sessions (id, user, csrf, created_ms, expires_ms) VALUES (?, ?, ?, ?, ?)')
	if !st.ok() {
		return ''
	}
	st.bind_text(1, id)
	st.bind_text(2, user)
	st.bind_text(3, token)
	st.bind_i64(4, now)
	st.bind_i64(5, now + s.ttl_ms)
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return ''
	}
	return id
}

// find 按 id 取会话；过期即删并返回零值（`id == ''` 表示没有）。
pub fn (s Sessions) find(id string) Session {
	mut out := Session{}
	if id == '' || !s.db.ok() {
		return out
	}
	mut st := s.db.prepare('SELECT id, user, csrf, created_ms, expires_ms FROM auth_sessions WHERE id = ?')
	if !st.ok() {
		return out
	}
	st.bind_text(1, id)
	rc := st.step()
	if rc != sqlite.step_row {
		st.finalize()
		return out
	}
	out.id = st.col_text(0)
	out.user = st.col_text(1)
	out.csrf = st.col_text(2)
	out.created_ms = st.col_i64(3)
	out.expires_ms = st.col_i64(4)
	st.finalize()
	if out.expires_ms <= time.now_ms() {
		s.destroy(out.id)
		return Session{}
	}
	return out
}

// destroy 删除一条会话；不存在返回 false。
pub fn (s Sessions) destroy(id string) bool {
	if id == '' || !s.db.ok() {
		return false
	}
	mut st := s.db.prepare('DELETE FROM auth_sessions WHERE id = ?')
	if !st.ok() {
		return false
	}
	st.bind_text(1, id)
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return false
	}
	return s.db.changes() > 0
}

// sweep 清掉所有过期会话，返回删除条数（后台任务里定期跑）。
pub fn (s Sessions) sweep() int {
	if !s.db.ok() {
		return 0
	}
	mut st := s.db.prepare('DELETE FROM auth_sessions WHERE expires_ms <= ?')
	if !st.ok() {
		return 0
	}
	st.bind_i64(1, time.now_ms())
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return 0
	}
	return s.db.changes()
}

// count 是会话来数（含尚未过期的；运维页面用）。
pub fn (s Sessions) count() int {
	if !s.db.ok() {
		return 0
	}
	return s.db.query_int('SELECT count(*) FROM auth_sessions')
}

// from_request 从请求的 cookie 取会话，一次做完「读 cookie → 查表 → 判过期」。
// 返回 `(Session, bool)`：自由函数可以多返回，方法不行。
pub fn from_request(s Sessions, req http.Request, cookie_name string) (Session, bool) {
	mut name := cookie_name
	if !is_token(name) {
		name = default_cookie_name
	}
	id := req.cookie(name)
	sess := s.find(id)
	if sess.id == '' {
		return Session{}, false
	}
	return sess, true
}
