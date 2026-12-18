import os
import sqlite

// SQLite 走运行时动态加载，所以这台机器没装库时用例应该“跳过”而不是“失败”。
// 设置环境变量 V_SQLITE_DLL 可以指向任意一份 sqlite3 动态库。
// 加载器的失败路径也验证一遍：库名不存在时 open 必须返回 !ok 且不崩。
// SQL 里不写引号字符串（本子集的字符串没有转义），文本值用 char(...) 造。

fn main() {
	mut lib := 'sqlite3.dll'
	given := os.getenv('V_SQLITE_DLL')
	if given != '' {
		lib = given
	}
	missing := sqlite.open_lib('no_such_sqlite_library.dll', ':memory:')
	println('missing_ok=${missing.ok()}')
	missing.close()
	// probe 只开内存库试探库能不能用，不碰磁盘：坏名字必须 false。
	println('probe_bad=${sqlite.probe('no_such_sqlite_library.dll')}')

	d := sqlite.open_lib(lib, ':memory:')
	if !d.ok() {
		println('SKIP: sqlite3 library not found')
		return
	}
	println('opened=true')
	println('probe_good=${sqlite.probe(lib)}')

	created := d.exec('CREATE TABLE t (id INTEGER, name TEXT)')
	println('created=${created}')
	i1 := d.exec('INSERT INTO t VALUES (1, char(97,108,112,104,97))')
	i2 := d.exec('INSERT INTO t VALUES (2, char(98,101,116,97))')
	i3 := d.exec('INSERT INTO t VALUES (3, char(103,97,109,109,97))')
	println('inserted=${i1 && i2 && i3}')
	println('rows=${d.query_int('SELECT COUNT(*) FROM t')}')
	println('sum=${d.query_int('SELECT SUM(id) FROM t')}')
	println('name=${d.query_text('SELECT name FROM t WHERE id = 2')}')
	println('has_row=${d.has_row()}')
	empty := d.query_text('SELECT name FROM t WHERE id = 99')
	println('empty_len=${empty.len}')
	println('empty_row=${d.has_row()}')

	bad := d.exec('THIS IS NOT SQL')
	println('bad=${bad}')
	println('bad_error_len=${d.error().len > 0}')
	d.close()
	println('closed=true')
}
