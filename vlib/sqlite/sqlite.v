module sqlite

// P3 的最小 SQLite：打开/执行/读一个整数/读一个文本/关闭。
//
// 库是运行时按名字加载的（Windows 走 LoadLibraryA，POSIX 走 dlopen），所以
// 链接阶段不依赖 sqlite3：没装库的程序跑起来会在 `ok()` 上返回 false，
// 而不是在加载期报缺 DLL。加载器与包装在 crt/funcs.c 的
// “dynamic libraries and SQLite” 一段。
//
// 能力边界（有意为之）：
//   - 一次性查询只读第一行第一列：`query_int`/`query_text` 各 prepare 一次、step 一次；
//   - 多行/多列/带参数走 `prepare` + `bind_*` + `step` + `col_*` + `finalize`；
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

// probe reports whether `lib` can be loaded and exposes the entry points the
// wrapper needs. It opens an in-memory database so nothing touches the disk;
// use it to pick a library name (or a candidate list) before opening a real path.
pub fn probe(lib string) bool {
	d := open_lib(lib, ':memory:')
	found := d.ok()
	d.close()
	return found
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

// ---- 预编译语句（ORM 层，P5 第五项）----
//
// 值走 `sqlite3_bind_*`，不再拼进 SQL 字符串，所以查询天然不受注入影响。
// 绑定下标从 1 开始（SQLite 的参数编号），读列下标从 0 开始。
// `step()` 返回 SQLite 原始码：100 有行、101 结束、其它是错误。

fn C.v_sqlite_prepare(h voidptr, sql string) voidptr
fn C.v_sqlite_bind_text(h voidptr, i i64, text string) i64
fn C.v_sqlite_bind_int(h voidptr, i i64, v i64) i64
fn C.v_sqlite_bind_null(h voidptr, i i64) i64
fn C.v_sqlite_step(h voidptr) i64
fn C.v_sqlite_stmt_reset(h voidptr) i64
fn C.v_sqlite_finalize(h voidptr) void
fn C.v_sqlite_col_count(h voidptr) i64
fn C.v_sqlite_col_type(h voidptr, i i64) i64
fn C.v_sqlite_col_int64(h voidptr, i i64) i64
fn C.v_sqlite_col_text(h voidptr, i i64) string
fn C.v_sqlite_changes(h voidptr) i64
fn C.v_sqlite_last_id(h voidptr) i64

// SQLITE_ROW / SQLITE_DONE，`step()` 的两个正常返回值。
pub const step_row = 100
pub const step_done = 101

// 列类型（`sqlite3_column_type`）：1 整数、2 浮点、3 文本、4 二进制、5 空。
pub const col_int = 1
pub const col_float = 2
pub const col_text = 3
pub const col_blob = 4
pub const col_null = 5

// Stmt 是一条预编译语句。用完必须 `finalize()`（或走 `orm` 的封装）。
pub struct Stmt {
pub:
	st voidptr
}

// prepare 编译一条语句。失败时句柄为 0，`ok()` 为 false，原因看 `db.error()`。
pub fn (d Db) prepare(sql string) Stmt {
	return Stmt{
		st: C.v_sqlite_prepare(d.h, sql)
	}
}

pub fn (s Stmt) ok() bool {
	return s.st != 0
}

pub fn (s Stmt) bind_text(i int, text string) bool {
	return C.v_sqlite_bind_text(s.st, i64(i), text) > 0
}

pub fn (s Stmt) bind_int(i int, v int) bool {
	return C.v_sqlite_bind_int(s.st, i64(i), i64(v)) > 0
}

// bind_i64 绑定 64 位整数（毫秒时间戳超过 32 位，`bind_int` 会截断）。
pub fn (s Stmt) bind_i64(i int, v i64) bool {
	return C.v_sqlite_bind_int(s.st, i64(i), v) > 0
}

pub fn (s Stmt) bind_null(i int) bool {
	return C.v_sqlite_bind_null(s.st, i64(i)) > 0
}

// step 推进一行：`step_row` 有新行、`step_done` 结束、其它是错误码。
pub fn (s Stmt) step() int {
	return int(C.v_sqlite_step(s.st))
}

// reset 复位语句并清空绑定，可以重新绑定再跑。
pub fn (s Stmt) reset() {
	C.v_sqlite_stmt_reset(s.st)
}

pub fn (s Stmt) cols() int {
	return int(C.v_sqlite_col_count(s.st))
}

// col_type 返回列类型码（见 `col_*` 常量）。
pub fn (s Stmt) col_type(i int) int {
	return int(C.v_sqlite_col_type(s.st, i64(i)))
}

pub fn (s Stmt) col_int(i int) int {
	return int(C.v_sqlite_col_int64(s.st, i64(i)))
}

// col_i64 读 64 位整数列（毫秒时间戳必须走这里）。
pub fn (s Stmt) col_i64(i int) i64 {
	return C.v_sqlite_col_int64(s.st, i64(i))
}

pub fn (s Stmt) col_text(i int) string {
	return C.v_sqlite_col_text(s.st, i64(i))
}

pub fn (s Stmt) col_null(i int) bool {
	return s.col_type(i) == col_null
}

pub fn (s Stmt) finalize() {
	C.v_sqlite_finalize(s.st)
}

// changes 是上一条语句改动的行数（UPDATE/DELETE 的收尾判断）。
pub fn (d Db) changes() int {
	return int(C.v_sqlite_changes(d.h))
}

// last_id 是最近一次 INSERT 的 rowid。
pub fn (d Db) last_id() int {
	return int(C.v_sqlite_last_id(d.h))
}

