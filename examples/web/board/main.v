// vlang-board 参考应用（P5 第九项）：veb + tmpl + static + orm/SQLite + auth + i18n。
//
// 构建（在仓库根执行）：
//   python vlib/compiler/vcc.py examples/web/board/main.v -o examples/web/board/board.exe
// 运行：
//   examples\web\board\board.exe -port 19600 -db board.db
// 浏览器打开 http://127.0.0.1:19600/ ，用 -admin-pass 给的管理员口令登录。
// 本机拦回环时加 `-host 0.0.0.0`，用局域网 IP 访问。
module main

import app
import flag
import os
import veb

fn main() {
	mut fs := flag.new_flagset('board')
	fs.string_flag('host', '127.0.0.1', '监听地址（本机拦回环时用 0.0.0.0）')
	fs.int_flag('port', 19600, 'HTTP 端口')
	fs.string_flag('db', 'board.db', 'SQLite 数据库文件')
	fs.string_flag('lib', '', 'sqlite3 动态库路径（默认先找系统路径，再找仓库 third/sqlite3）')
	fs.bool_flag('seed', true, '数据库为空时写入示例文章与评论')
	fs.string_flag('admin-pass', 'admin12345', '空用户库时创建的管理员密码（示例默认值，生产必须改）')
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
	admin_pass := fs.get_string('admin-pass')

	d := app.open_db(lib, db_path)
	if !d.ok() {
		println(app.fill2(app.msg_no_db, 'path', db_path, 'why', d.error()))
		return
	}
	n, serr := app.setup(d, seed, admin_pass)
	if serr != '' {
		println(serr)
		return
	}
	if n > 0 {
		println('board: applied ' + '${n}' + ' migration(s)')
	}

	// 模板、文案、静态资源都在 exe 旁边，从仓库根或例子目录里跑都能找到。
	base := os.dir(os.executable())
	pages, terr := app.load_templates(base)
	if terr != '' {
		println(app.fill1(app.msg_no_templates, 'why', terr))
		return
	}
	cat, cerr := app.load_catalog(base)
	if cerr != '' {
		println(cerr)
		return
	}
	missing := cat.missing()
	if missing.len > 0 {
		println('board: ${missing.len} empty cell(s) in i18n CSV, first: ' + missing[0])
	}

	langs := app.supported_langs()
	mut store := app.Store{}
	store.db = d
	store.posts = app.posts_model()
	store.comments = app.comments_model()
	store.users = app.users_model()
	store.pages = pages
	store.cat = cat
	store.langs = langs
	store.sess = app.open_sessions(d)

	a := app.build(store, base)
	println('board: listening on http://' + host + ':' + '${port}' + '/')
	println('board: sign in as admin with the password from -admin-pass')
	srv := veb.serve_app(a, host, port, 0)
	if !srv.ok() {
		println(app.fill2(app.msg_bind_failed, 'host', host, 'port', '${port}'))
		return
	}
	srv.run(app.new_guard(a, store.sess, app.cookie_name, langs))
}
