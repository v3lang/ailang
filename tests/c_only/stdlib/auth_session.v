// `auth` 的会话表：建表、创建、查找、过期、销毁、清扫，全在 `:memory:` 上跑。
// 库缺失时按既有约定打印 SKIP（`V_SQLITE_DLL` 可指定任意一份 sqlite3）。
import auth
import net.http
import os
import sqlite

// 库名：环境变量优先，其次是系统路径上的 sqlite3.dll，最后是仓库自带的副本。
fn resolve_lib() string {
	g := os.getenv('V_SQLITE_DLL')
	if g != '' {
		return g
	}
	probe := sqlite.open_lib('sqlite3.dll', ':memory:')
	if probe.ok() {
		probe.close()
		return 'sqlite3.dll'
	}
	return 'third/sqlite3/sqlite3.dll'
}

fn request_with_cookie(id string) http.Request {
	mut req := http.Request{}
	req.method = 'GET'
	mut h := http.Header{}
	h.name = 'Cookie'
	h.value = 'vlang_sid=' + id
	req.headers << h
	return req
}

fn main() {
	d := sqlite.open_lib(resolve_lib(), ':memory:')
	if !d.ok() {
		println('SKIP: sqlite3 library not found')
		return
	}
	s := auth.new_sessions(d, 60000)
	println('init=${s.init()} init_again=${s.init()}')
	id := s.create('ada')
	println('id_len=${id.len} count=${s.count()}')
	sess := s.find(id)
	println('find user=${sess.user} csrf_len=${sess.csrf.len} same_id=${sess.id == id}')
	println('missing=${s.find('nope').id == ''} empty=${s.find('').id == ''}')

	me, ok := auth.from_request(s, request_with_cookie(id), 'vlang_sid')
	println('from_request ok=${ok} user=${me.user}')
	_, bad := auth.from_request(s, request_with_cookie('nope'), 'vlang_sid')
	println('from_request_bad=${bad}')

	// 过期：把 expires_ms 改到过去，find 应判过期并顺手删掉
	d.exec('UPDATE auth_sessions SET expires_ms = 1')
	gone := s.find(id)
	println('expired=${gone.id == ''} count_after_expire=${s.count()}')

	// 销毁
	id2 := s.create('grace')
	println('destroy=${s.destroy(id2)} destroy_again=${s.destroy(id2)}')

	// 清扫：只删过期行
	id3 := s.create('alan')
	println('created3=${id3.len > 0}')
	d.exec("UPDATE auth_sessions SET expires_ms = 1 WHERE user = 'alan'")
	println('sweep=${s.sweep()} left=${s.count()}')

	// 非法 cookie 名回落到默认名，避免往响应头里塞奇怪字符
	println('cookie_fallback=${auth.session_cookie('bad name', 'x', 0, false).starts_with('vlang_sid=')}')
	d.close()
}
