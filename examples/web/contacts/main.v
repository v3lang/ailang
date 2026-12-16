// Web 版通讯录示例（P5 第五项配套）：veb 路由 + tmpl 模板 + static 静态资源 + orm/SQLite。
//
// 构建（在仓库根执行）：
//   python vlib/compiler/vcc.py examples/web/contacts/main.v -o examples/web/contacts/contacts.exe
// 运行：
//   examples\web\contacts\contacts.exe -port 19500 -db contacts.db
// 浏览器打开 http://127.0.0.1:19500/ 。
module main

import app
import flag
import os
import veb

fn main() {
	mut fs := flag.new_flagset('contacts')
	fs.string_flag('host', '127.0.0.1', '监听地址（本机拦回环时用 0.0.0.0）')
	fs.int_flag('port', 19500, 'HTTP 端口')
	fs.string_flag('db', 'contacts.db', 'SQLite 数据库文件')
	fs.string_flag('lib', '', 'sqlite3 动态库路径（默认先找系统路径，再找仓库 third/sqlite3）')
	fs.bool_flag('seed', true, '数据库为空时写入示例联系人')
	if !fs.parse_os_args() {
		println(fs.error())
		println(fs.usage_text())
		return
	}
	host := fs.get_string('host')
	port := fs.get_int('port')
	db_path := fs.get_string('db')
	lib := fs.get_string('lib')
	seed := fs.get_bool('seed')

	d := app.open_db(lib, db_path)
	if !d.ok() {
		println(app.fill2(app.msg_no_db, 'path', db_path, 'why', d.error()))
		return
	}
	n, serr := app.setup(d, seed)
	if serr != '' {
		println(serr)
		return
	}
	if n > 0 {
		println('contacts: applied ' + '${n}' + ' migration(s)')
	}

	// 模板和静态资源都在 exe 旁边，从仓库根或例子目录里跑都能找到。
	base := os.dir(os.executable())
	pages, terr := app.load_templates(base)
	if terr != '' {
		println(terr)
		return
	}
	mut store := app.Store{}
	store.db = d
	store.model = app.model()
	store.pages = pages

	a := app.build(store, base)
	println('contacts: listening on http://' + host + ':' + '${port}' + '/')
	veb.run(a, host, port)
}
