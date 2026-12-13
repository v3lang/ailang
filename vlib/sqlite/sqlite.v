module sqlite

// P3 的最小 SQLite：打开/执行/读一个整数/读一个文本/关闭。
//
// 库是运行时按名字加载的（Windows 走 LoadLibraryA，POSIX 走 dlopen），所以
// 链接阶段不依赖 sqlite3：没装库的程序跑起来会在 `ok()` 上返回 false，
// 而不是在加载期报缺 DLL。加载器与包装在 crt/funcs.c 的
// “dynamic libraries and SQLite” 一段。
//
// 能力边界（有意为之）：
//   - 只读第一行第一列：`query_int`/`query_text` 各 prepare 一次、step 一次；
//   - 没有参数绑定，SQL 请自行转义（本子集也没有 blob）；
//   - `exec` 会一直 step 到结束，适合 CREATE/INSERT/UPDATE。

fn C.v_sqlite_open(lib string, path string) voidptr
fn C.v_sqlite_ok(h voidptr) i64
fn C.v_sqlite_exec(h voidptr, sql string) i64
fn C.v_sqlite_query_int(h voidptr, sql string) i64
fn C.v_sqlite_query_text(h voidptr, sql string) string
fn C.v_sqlite_has_row(h voidptr) i64
fn C.v_sqlite_error(h voidptr) string
fn C.v_sqlite_close(h voidptr) void

// Db owns one open database handle.
pub struct Db {
pub:
	h voidptr
}

// open opens `path` with the platform default library name.
pub fn open(path string) Db {
	return open_lib('sqlite3.dll', path)
}

// open_lib loads `lib` first and then opens `path`. Use it when the library has
// a non-default name or lives in a directory that is not on the search path.
pub fn open_lib(lib string, path string) Db {
	return Db{
		h: C.v_sqlite_open(lib, path)
	}
}

// ok reports whether a library was loaded and the database opened.
pub fn (d Db) ok() bool {
	return C.v_sqlite_ok(d.h) > 0
}

// exec runs every statement in `sql` to completion.
pub fn (d Db) exec(sql string) bool {
	return C.v_sqlite_exec(d.h, sql) > 0
}

// query_int returns column 0 of the first row as an integer (0 when empty).
pub fn (d Db) query_int(sql string) int {
	return int(C.v_sqlite_query_int(d.h, sql))
}

// query_text returns column 0 of the first row as text ("" when empty).
pub fn (d Db) query_text(sql string) string {
	return C.v_sqlite_query_text(d.h, sql)
}

// has_row tells whether the last query produced a row.
pub fn (d Db) has_row() bool {
	return C.v_sqlite_has_row(d.h) > 0
}

// error is the catalog text of the last failure, or SQLite's own message.
pub fn (d Db) error() string {
	return C.v_sqlite_error(d.h)
}

// close releases the database and the loaded library.
pub fn (d Db) close() {
	C.v_sqlite_close(d.h)
}
