// `orm` 全链路：建表、CRUD、搜索、迁移、事务、连接池，全部在 `:memory:` 上跑。
// 库缺失时按既有约定打印 SKIP 而不是失败（设置 V_SQLITE_DLL 可指定任意一份 sqlite3）。
import orm
import os
import strings
import sqlite

fn open_mem() sqlite.Db {
	return sqlite.open_lib(resolve_lib(), ':memory:')
}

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

fn join_names(items []string) string {
	if items.len == 0 {
		return ''
	}
	return strings.join(items, ',')
}

fn join_ints(items []int) string {
	mut out := ''
	mut i := 0
	for i < items.len {
		if i > 0 {
			out = out + ','
		}
		out = out + '${items[i]}'
		i = i + 1
	}
	return out
}

fn contacts_model() orm.Model {
	mut m := orm.new_model('contacts')
	m.add_pk()
	m.add_text_required('name')
	m.add_text('phone')
	m.add_text_default('note', "'-'")
	m.add_int('age')
	return m
}

fn main() {
	d := open_mem()
	if !d.ok() {
		println('SKIP: sqlite3 library not found')
		return
	}
	m := contacts_model()
	println('pk=${m.pk_name()} cols=${join_names(m.column_names())}')
	println('data=${join_names(m.data_columns())} has_phone=${m.has('phone')} has_nope=${m.has('nope')}')
	println(m.create_sql())
	ct, cterr := orm.create_table(d, m)
	println('create_table=${ct} err=[${cterr}]')

	// 插入：值走绑定，带引号的姓名与 SQL 片段都当普通文本
	mut r1 := orm.new_row()
	r1.set_text('name', "O'Brien")
	r1.set_text('phone', '555-0100')
	r1.set_int('age', 30)
	id1, e1 := orm.insert(d, m, r1)
	mut r2 := orm.new_row()
	r2.set_text('name', "x'); DROP TABLE contacts; --")
	r2.set_text('phone', '555-0101')
	r2.set_int('age', 25)
	id2, e2 := orm.insert(d, m, r2)
	mut r3 := orm.new_row()
	r3.set_text('name', 'Alice')
	r3.set_text('phone', '555-0199')
	r3.set_int('age', 41)
	id3, e3 := orm.insert(d, m, r3)
	println('ids=${id1},${id2},${id3} errs=[${e1}${e2}${e3}]')

	// 读一行
	one, found, ferr := orm.find(d, m, id1)
	println('find found=${found} name=${one.text('name')} age=${one.int('age')} default_note=${one.text('note')} err=[${ferr}]')
	_, missing, _ := orm.find(d, m, 999)
	println('find_missing=${missing}')

	// 全部 + 安全排序（注入的 ORDER BY 被拒，退回主键升序）
	rows, _ := orm.all(d, m, 'age DESC', 0, 0)
	println('all=${rows.len} first=${rows[0].text('name')} last=${rows[rows.len - 1].text('name')}')
	badrows, _ := orm.all(d, m, 'name; DROP TABLE contacts; --', 0, 0)
	println('all_bad_order=${badrows.len} kept=${d.query_int('SELECT count(*) FROM contacts')}')
	paged, _ := orm.all(d, m, 'id ASC', 2, 1)
	println('page2=${paged.len} first=${paged[0].text('name')}')

	// 等值 + LIKE 搜索（% 与 _ 会被转义成字面量）
	eq, _ := orm.find_eq_text(d, m, 'phone', '555-0199')
	println('eq=${eq.len} name=${eq[0].text('name')}')
	hit, _ := orm.search(d, m, ['name', 'phone'], '555', 10)
	println('search=${hit.len}')
	pct, _ := orm.search(d, m, ['name'], '100%', 10)
	println('search_percent_literal=${pct.len}')
	quote, _ := orm.search(d, m, ['name'], "O'Brien", 10)
	println('search_quote=${quote.len} pattern=${orm.like_pattern('a_b%c')}')
	_, noerr := orm.search(d, m, []string{}, 'x', 10)
	println('search_no_cols_err=[${noerr}]')

	// 更新 / 删除 / 计数 / 存在性
	mut upd := orm.new_row()
	upd.set_text('name', 'Alice Cooper')
	upd.set_text('phone', '555-0200')
	upd.set_int('age', 42)
	uok, uerr := orm.update(d, m, upd, id3)
	after, _, _ := orm.find(d, m, id3)
	println('update=${uok} err=[${uerr}] name=${after.text('name')} age=${after.int('age')}')
	uok2, _ := orm.update(d, m, upd, 999)
	println('update_missing=${uok2}')
	dok, derr := orm.delete(d, m, id2)
	n := d.query_int('SELECT count(*) FROM contacts')
	println('delete=${dok} err=[${derr}] rows_after=${n}')
	dok2, _ := orm.delete(d, m, 999)
	ex1, _ := orm.exists(d, m, id1)
	ex2, _ := orm.exists(d, m, id2)
	cnt, cerr := orm.count(d, m)
	println('delete_missing=${dok2} exists=${ex1}/${ex2} count=${cnt} err=[${cerr}]')

	// 迁移：两条按版本递增，重复跑不再应用
	mut mg1 := orm.new_migration(1, 'initial')
	mg1.add(m.create_sql())
	mut mg2 := orm.new_migration(2, 'add email')
	mg2.add('ALTER TABLE contacts ADD COLUMN email TEXT')
	ap, mgerr := orm.migrate(d, [mg1, mg2])
	println('migrated=${ap} err=[${mgerr}] version=${orm.schema_version(d)}')
	ap2, _ := orm.migrate(d, [mg1, mg2])
	println('migrated_again=${ap2}')
	vers := orm.applied_versions(d)
	println('versions=${join_ints(vers)}')

	// 迁移失败要回滚且不记版本
	mut bad := orm.new_migration(3, 'broken')
	bad.add('CREATE TABLE ok_table (id INTEGER)')
	bad.add('THIS IS NOT SQL')
	ap3, baderr := orm.migrate(d, [bad])
	println('migrate_bad=${ap3} version=${orm.schema_version(d)} err_nonempty=${baderr.len > 0}')

	// 事务：回滚后行数不变
	println('begin=${orm.begin(d)}')
	mut tr := orm.new_row()
	tr.set_text('name', 'Temp')
	tr.set_int('age', 1)
	tid, _ := orm.insert(d, m, tr)
	in_tx := d.query_int('SELECT count(*) FROM contacts')
	println('tx_insert=${tid > 0} rows_in_tx=${in_tx} rollback=${orm.rollback(d)} rows_after=${d.query_int('SELECT count(*) FROM contacts')}')
	println('commit_empty=${orm.commit(d)}')

	// 连接池：固定大小、取尽后 -1、归还可复用
	mut p := orm.open_pool_lib(resolve_lib(), ':memory:', 3)
	println('pool ok=${p.ok()} free=${p.free_count()}')
	a := p.acquire()
	b := p.acquire()
	c := p.acquire()
	fourth := p.acquire()
	println('acquire=${a},${b},${c} fourth=${fourth} free=${p.free_count()}')
	p.release(b)
	println('released_1 free=${p.free_count()} reuse=${p.acquire()}')
	p.release(0)
	p.release(1)
	p.release(2)
	p.release(99)
	println('released_all free=${p.free_count()} at7_ok=${p.at(7).ok()}')
	p.close_all()
	println('closed free=${p.free_count()}')
	badpool := orm.open_pool_lib('no_such_library.dll', ':memory:', 2)
	println('pool_missing_ok=${badpool.ok()} err_nonempty=${badpool.err.len > 0}')
	d.close()
}
