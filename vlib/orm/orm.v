// `orm`：建在 `sqlite` 预编译语句之上的极简表映射（P5 第五项）。
//
// 本子集没有反射，所以“结构体映射”不做自动推导，而是**显式声明**列：
//
//   mut m := orm.new_model('contacts')
//   m.add_text_required('name')
//   m.add_text('phone')
//   m.add_int('age')
//
// 声明一次，schema、INSERT、UPDATE、SELECT 的列顺序全由它决定；行数据用
// `Row`（有序 `Cell`）承载，读写都是 `row.text('phone')` / `row.set_int('age', 30)`。
// 值一律走 `?` 绑定，SQL 里不拼用户输入。
//
// 事务、迁移、连接池也在这里：`begin/commit/rollback`、`migrate`（`schema_migrations`
// 记版本）、`Pool`（固定大小句柄池 + 互斥锁）。
module orm

import sqlite
import strings

// 列。`kind` 只有 'int' 与 'text' 两种：本子集的运行时还搬不动二进制。
pub struct Column {
pub mut:
	name        string
	kind        string
	not_null    bool
	unique      bool
	pk          bool
	default_sql string
}

// 表。列顺序即 schema 顺序，`id`（主键）由 `add_pk()` 加在第一位。
pub struct Model {
pub mut:
	name    string
	columns []Column
}

pub fn new_model(name string) Model {
	mut m := Model{}
	m.name = name
	return m
}

// add_pk 加 `id INTEGER PRIMARY KEY AUTOINCREMENT`。一个表只应有一个。
pub fn (mut m Model) add_pk() {
	mut c := Column{}
	c.name = 'id'
	c.kind = 'int'
	c.pk = true
	m.columns << c
}

pub fn (mut m Model) add_text(name string) {
	mut c := Column{}
	c.name = name
	c.kind = 'text'
	m.columns << c
}

pub fn (mut m Model) add_int(name string) {
	mut c := Column{}
	c.name = name
	c.kind = 'int'
	m.columns << c
}

pub fn (mut m Model) add_text_required(name string) {
	mut c := Column{}
	c.name = name
	c.kind = 'text'
	c.not_null = true
	m.columns << c
}

pub fn (mut m Model) add_text_unique(name string) {
	mut c := Column{}
	c.name = name
	c.kind = 'text'
	c.unique = true
	m.columns << c
}

// add_text_default 加带 SQL 默认值的文本列（默认值是 SQL 片段，不是绑定值）。
pub fn (mut m Model) add_text_default(name string, default_sql string) {
	mut c := Column{}
	c.name = name
	c.kind = 'text'
	c.default_sql = default_sql
	m.columns << c
}

// pk_name 返回主键列名；没有主键给 'id'。
pub fn (m Model) pk_name() string {
	mut i := 0
	for i < m.columns.len {
		if m.columns[i].pk {
			return m.columns[i].name
		}
		i = i + 1
	}
	return 'id'
}

// column_names 返回所有列名（含主键）。
pub fn (m Model) column_names() []string {
	mut out := []string{}
	mut i := 0
	for i < m.columns.len {
		out << m.columns[i].name
		i = i + 1
	}
	return out
}

// data_columns 返回除主键外的列名，即 INSERT/UPDATE 要写的那些。
pub fn (m Model) data_columns() []string {
	mut out := []string{}
	mut i := 0
	for i < m.columns.len {
		if !m.columns[i].pk {
			out << m.columns[i].name
		}
		i = i + 1
	}
	return out
}

pub fn (m Model) has(name string) bool {
	mut i := 0
	for i < m.columns.len {
		if m.columns[i].name == name {
			return true
		}
		i = i + 1
	}
	return false
}

// create_sql 给出 `CREATE TABLE IF NOT EXISTS`。主键列单独成句，其余按声明顺序。
pub fn (m Model) create_sql() string {
	mut parts := []string{}
	mut i := 0
	for i < m.columns.len {
		c := m.columns[i]
		parts << column_sql(c)
		i = i + 1
	}
	return 'CREATE TABLE IF NOT EXISTS ' + m.name + ' (' + strings.join(parts, ', ') + ')'
}

fn column_sql(c Column) string {
	mut s := c.name + ' '
	if c.kind == 'int' {
		s = s + 'INTEGER'
	} else {
		s = s + 'TEXT'
	}
	if c.pk {
		return s + ' PRIMARY KEY AUTOINCREMENT'
	}
	if c.not_null {
		s = s + ' NOT NULL'
	}
	if c.unique {
		s = s + ' UNIQUE'
	}
	if c.default_sql != '' {
		s = s + ' DEFAULT ' + c.default_sql
	}
	return s
}

// select_sql 是最常用的投影：所有列按声明顺序。
pub fn (m Model) select_sql() string {
	return 'SELECT ' + strings.join(m.column_names(), ', ') + ' FROM ' + m.name
}

// ---- 一行数据 ----

// 一个字段：文本与整数各自存，`is_num` 记住类型。
pub struct Cell {
pub mut:
	name   string
	text   string
	num    int
	is_num bool
}

// Row 是表的一行，字段有序，按名字读写。
pub struct Row {
pub mut:
	cells []Cell
}

pub fn new_row() Row {
	return Row{}
}

pub fn (mut r Row) set_text(name string, v string) {
	mut i := 0
	for i < r.cells.len {
		if r.cells[i].name == name {
			r.cells[i].text = v
			r.cells[i].is_num = false
			return
		}
		i = i + 1
	}
	mut c := Cell{}
	c.name = name
	c.text = v
	r.cells << c
}

pub fn (mut r Row) set_int(name string, v int) {
	mut i := 0
	for i < r.cells.len {
		if r.cells[i].name == name {
			r.cells[i].num = v
			r.cells[i].text = '${v}'
			r.cells[i].is_num = true
			return
		}
		i = i + 1
	}
	mut c := Cell{}
	c.name = name
	c.num = v
	c.text = '${v}'
	c.is_num = true
	r.cells << c
}

pub fn (r Row) has(name string) bool {
	mut i := 0
	for i < r.cells.len {
		if r.cells[i].name == name {
			return true
		}
		i = i + 1
	}
	return false
}

pub fn (r Row) text(name string) string {
	mut i := 0
	for i < r.cells.len {
		if r.cells[i].name == name {
			return r.cells[i].text
		}
		i = i + 1
	}
	return ''
}

pub fn (r Row) int(name string) int {
	mut i := 0
	for i < r.cells.len {
		if r.cells[i].name == name {
			return r.cells[i].num
		}
		i = i + 1
	}
	return 0
}

pub fn (r Row) id() int {
	return r.int('id')
}

pub fn (r Row) names() []string {
	mut out := []string{}
	mut i := 0
	for i < r.cells.len {
		out << r.cells[i].name
		i = i + 1
	}
	return out
}

// ---- 事务 ----

pub fn begin(db sqlite.Db) bool {
	return db.exec('BEGIN')
}

pub fn commit(db sqlite.Db) bool {
	return db.exec('COMMIT')
}

pub fn rollback(db sqlite.Db) bool {
	return db.exec('ROLLBACK')
}

// ---- 单表 CRUD ----

// create_table 建表（幂等）。
pub fn create_table(db sqlite.Db, m Model) (bool, string) {
	sql := m.create_sql()
	if db.exec(sql) {
		return true, ''
	}
	return false, db.error()
}

// insert 写一行，返回自增主键。`row` 里没给的列不写进 INSERT，
// 交给表的 `DEFAULT`（`add_text_default`）；都没有时走 `DEFAULT VALUES`。
pub fn insert(db sqlite.Db, m Model, row Row) (int, string) {
	cols := present_columns(m, row)
	mut sql := 'INSERT INTO ' + m.name + ' DEFAULT VALUES'
	if cols.len > 0 {
		mut marks := []string{}
		mut i := 0
		for i < cols.len {
			marks << '?'
			i = i + 1
		}
		sql = 'INSERT INTO ' + m.name + ' (' + strings.join(cols, ', ') + ') VALUES (' + strings.join(marks, ', ') + ')'
	}
	st := db.prepare(sql)
	if !st.ok() {
		return 0, db.error()
	}
	mut k := 0
	for k < cols.len {
		bind_cell(st, k + 1, m, row, cols[k])
		k = k + 1
	}
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return 0, db.error()
	}
	return db.last_id(), ''
}

// update 按主键改一行；同样只写 `row` 里给了的列，所以「只改某一列」直接给那一列就行。
// 改了 0 行（不存在）时返回 false。
pub fn update(db sqlite.Db, m Model, row Row, id int) (bool, string) {
	cols := present_columns(m, row)
	if cols.len == 0 {
		return false, msg_update_empty
	}
	pk := m.pk_name()
	mut sets := []string{}
	mut i := 0
	for i < cols.len {
		sets << cols[i] + ' = ?'
		i = i + 1
	}
	sql := 'UPDATE ' + m.name + ' SET ' + strings.join(sets, ', ') + ' WHERE ' + pk + ' = ?'
	st := db.prepare(sql)
	if !st.ok() {
		return false, db.error()
	}
	mut k := 0
	for k < cols.len {
		bind_cell(st, k + 1, m, row, cols[k])
		k = k + 1
	}
	st.bind_int(cols.len + 1, id)
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return false, db.error()
	}
	return db.changes() > 0, ''
}

// delete 按主键删一行。
pub fn delete(db sqlite.Db, m Model, id int) (bool, string) {
	pk := m.pk_name()
	sql := 'DELETE FROM ' + m.name + ' WHERE ' + pk + ' = ?'
	st := db.prepare(sql)
	if !st.ok() {
		return false, db.error()
	}
	st.bind_int(1, id)
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return false, db.error()
	}
	return db.changes() > 0, ''
}

fn delete_where_id(db sqlite.Db, m Model, id int) (bool, string) {
	pk := m.pk_name()
	sql := 'DELETE FROM ' + m.name + ' WHERE ' + pk + ' = ?'
	st := db.prepare(sql)
	if !st.ok() {
		return false, db.error()
	}
	st.bind_int(1, id)
	rc := st.step()
	st.finalize()
	if rc != sqlite.step_done {
		return false, db.error()
	}
	return db.changes() > 0, ''
}

// find 按主键取一行。第三返回值是错误文本（空串表示没问题）。
pub fn find(db sqlite.Db, m Model, id int) (Row, bool, string) {
	sql := m.select_sql() + ' WHERE ' + m.pk_name() + ' = ?'
	st := db.prepare(sql)
	if !st.ok() {
		return new_row(), false, db.error()
	}
	st.bind_int(1, id)
	rc := st.step()
	if rc != sqlite.step_row {
		st.finalize()
		if rc != sqlite.step_done {
			return new_row(), false, db.error()
		}
		return new_row(), false, ''
	}
	row := read_row(st, m)
	st.finalize()
	return row, true, ''
}

// all 列出所有行。`order` 只能是列名加 ASC/DESC，其它字符一律忽略。
pub fn all(db sqlite.Db, m Model, order string, limit int, offset int) ([]Row, string) {
	mut sql := m.select_sql()
	sql = sql + ' ORDER BY ' + safe_order(m, order)
	if limit > 0 {
		sql = sql + ' LIMIT ' + '${limit}' + ' OFFSET ' + '${offset}'
	}
	st := db.prepare(sql)
	if !st.ok() {
		return []Row{}, db.error()
	}
	out := collect_rows(st, m)
	st.finalize()
	return out, ''
}

// find_eq_text 按一个文本列等值查（`WHERE col = ?`）。
pub fn find_eq_text(db sqlite.Db, m Model, col string, value string) ([]Row, string) {
	sql := m.select_sql() + ' WHERE ' + col + ' = ? ORDER BY ' + m.pk_name()
	st := db.prepare(sql)
	if !st.ok() {
		return []Row{}, db.error()
	}
	st.bind_text(1, value)
	out := collect_rows(st, m)
	st.finalize()
	return out, ''
}

// count 数行数。
pub fn count(db sqlite.Db, m Model) (int, string) {
	sql := 'SELECT count(*) FROM ' + m.name
	st := db.prepare(sql)
	if !st.ok() {
		return 0, db.error()
	}
	rc := st.step()
	mut n := 0
	if rc == sqlite.step_row {
		n = st.col_int(0)
	}
	st.finalize()
	if rc != sqlite.step_row {
		return 0, db.error()
	}
	return n, ''
}

// exists 判断主键是否存在。
pub fn exists(db sqlite.Db, m Model, id int) (bool, string) {
	sql := 'SELECT 1 FROM ' + m.name + ' WHERE ' + m.pk_name() + ' = ?'
	st := db.prepare(sql)
	if !st.ok() {
		return false, db.error()
	}
	st.bind_int(1, id)
	rc := st.step()
	st.finalize()
	if rc == sqlite.step_row {
		return true, ''
	}
	if rc == sqlite.step_done {
		return false, ''
	}
	return false, db.error()
}

// search 在若干文本列里做 `LIKE %term%`（大小写不敏感只对 ASCII 生效）。
// 每个模式都绑成参数，`%`/`_`/`\` 先转义再配 `ESCAPE '\'`。
pub fn search(db sqlite.Db, m Model, cols []string, term string, limit int) ([]Row, string) {
	if cols.len == 0 {
		return []Row{}, msg_no_search_columns
	}
	mut conds := []string{}
	mut i := 0
	for i < cols.len {
		conds << cols[i] + " LIKE ? ESCAPE '\\'"
		i = i + 1
	}
	mut sql := m.select_sql() + ' WHERE (' + strings.join(conds, ' OR ') + ') ORDER BY ' + m.pk_name()
	if limit > 0 {
		sql = sql + ' LIMIT ' + '${limit}'
	}
	st := db.prepare(sql)
	if !st.ok() {
		return []Row{}, db.error()
	}
	pat := like_pattern(term)
	mut k := 0
	for k < cols.len {
		st.bind_text(k + 1, pat)
		k = k + 1
	}
	out := collect_rows(st, m)
	st.finalize()
	return out, ''
}

// search_page 是 search 的分页版本：`limit <= 0` 表示不分页。
pub fn search_page(db sqlite.Db, m Model, cols []string, term string, limit int, offset int) ([]Row, string) {
	if cols.len == 0 {
		return []Row{}, msg_no_search_columns
	}
	mut sql := m.select_sql() + ' WHERE ' + like_where(cols) + ' ORDER BY ' + m.pk_name()
	if limit > 0 {
		sql = sql + ' LIMIT ' + '${limit}' + ' OFFSET ' + '${offset}'
	}
	st := db.prepare(sql)
	if !st.ok() {
		return []Row{}, db.error()
	}
	bind_like(st, cols.len, term)
	out := collect_rows(st, m)
	st.finalize()
	return out, ''
}

// count_search 数 search 命中的行数，给分页算总页数用。
pub fn count_search(db sqlite.Db, m Model, cols []string, term string) (int, string) {
	if cols.len == 0 {
		return 0, msg_no_search_columns
	}
	sql := 'SELECT count(*) FROM ' + m.name + ' WHERE ' + like_where(cols)
	st := db.prepare(sql)
	if !st.ok() {
		return 0, db.error()
	}
	bind_like(st, cols.len, term)
	rc := st.step()
	if rc != sqlite.step_row {
		st.finalize()
		return 0, db.error()
	}
	n := st.col_int(0)
	st.finalize()
	return n, ''
}

// like_where 拼 `(a LIKE ? ESCAPE '\' OR b LIKE ...)`，每个列一个占位符。
fn like_where(cols []string) string {
	mut conds := []string{}
	mut i := 0
	for i < cols.len {
		conds << cols[i] + " LIKE ? ESCAPE '\\'"
		i = i + 1
	}
	return '(' + strings.join(conds, ' OR ') + ')'
}

// bind_like 把同一个模式绑到前 `n` 个占位符上。
fn bind_like(st sqlite.Stmt, n int, term string) {
	pat := like_pattern(term)
	mut k := 0
	for k < n {
		st.bind_text(k + 1, pat)
		k = k + 1
	}
}

// like_pattern 把用户输入变成 `%...%`，转义 LIKE 的元字符。
pub fn like_pattern(term string) string {
	mut b := strings.new_builder(term.len + 2)
	b.write_string('%')
	mut i := 0
	for i < term.len {
		ch := strings.byte_at(term, i)
		if ch == 92 || ch == 37 || ch == 95 {
			b.write_string('\\')
		}
		b.write_string(term[i..i + 1])
		i = i + 1
	}
	b.write_string('%')
	return b.str()
}

// ---- 内部 ----

// present_columns 是 `row` 里真的给了值的列（按 schema 顺序）。
fn present_columns(m Model, row Row) []string {
	mut out := []string{}
	cols := m.data_columns()
	mut i := 0
	for i < cols.len {
		if row.has(cols[i]) {
			out << cols[i]
		}
		i = i + 1
	}
	return out
}

fn bind_cell(st sqlite.Stmt, idx int, m Model, row Row, col string) {	mut i := 0
	for i < m.columns.len {
		if m.columns[i].name == col {
			if m.columns[i].kind == 'int' {
				st.bind_int(idx, row.int(col))
			} else {
				st.bind_text(idx, row.text(col))
			}
			return
		}
		i = i + 1
	}
	st.bind_null(idx)
}

fn read_row(st sqlite.Stmt, m Model) Row {
	mut row := new_row()
	mut i := 0
	for i < m.columns.len {
		c := m.columns[i]
		if c.kind == 'int' {
			row.set_int(c.name, st.col_int(i))
		} else {
			row.set_text(c.name, st.col_text(i))
		}
		i = i + 1
	}
	return row
}

fn collect_rows(st sqlite.Stmt, m Model) []Row {
	mut out := []Row{}
	for {
		rc := st.step()
		if rc != sqlite.step_row {
			break
		}
		out << read_row(st, m)
	}
	return out
}

// safe_order 只放行 `列名 [ASC|DESC]`：其它陌生字符一律拒绝，退回主键升序。
// 排序方向是代码给的，但这里也不信任调用方，免得把用户输入拼进 ORDER BY。
fn safe_order(m Model, order string) string {
	def := m.pk_name() + ' ASC'
	if order == '' {
		return def
	}
	mut item := strings.trim_space(order)
	comma := strings.index_of(item, ',')
	if comma > 0 {
		item = strings.trim_space(item[0..comma])
	}
	// 拆成 [标识符, 可选 ASC/DESC]
	mut parts := strings.split(item, ' ')
	mut words := []string{}
	mut i := 0
	for i < parts.len {
		w := strings.trim_space(parts[i])
		if w != '' {
			words << w
		}
		i = i + 1
	}
	if words.len == 0 || words.len > 2 {
		return def
	}
	if !ident_ok(words[0]) {
		return def
	}
	mut dir := 'ASC'
	if words.len == 2 {
		up := strings.to_upper(words[1])
		if up != 'ASC' && up != 'DESC' {
			return def
		}
		dir = up
	}
	return words[0] + ' ' + dir
}

// ident_ok 只接受 `[A-Za-z_][A-Za-z0-9_]*`。
fn ident_ok(s string) bool {
	if s.len == 0 {
		return false
	}
	mut i := 0
	for i < s.len {
		ch := strings.byte_at(s, i)
		ok := (ch >= 97 && ch <= 122) || (ch >= 65 && ch <= 90) || ch == 95 || (i > 0 && ch >= 48 && ch <= 57)
		if !ok {
			return false
		}
		i = i + 1
	}
	return true
}
