// __NAME__：`v new` 生成的起步项目。
//
// 在项目目录里运行（`v.bat run` / `./v.sh run`，或 python <仓库>/vlib/compiler/vcmd.py run），
// 然后打开 http://127.0.0.1:3000/ 。
module main

import flag
import net.http
import veb

fn index(c veb.Ctx) http.Response {
	body := '<!doctype html><html lang="zh"><head><meta charset="utf-8"><title>__NAME__</title></head><body style="font-family: system-ui; margin: 4rem auto; max-width: 40rem"><h1>__NAME__</h1><p>vlang 项目已经跑起来了。</p><ul><li><a href="/healthz">/healthz</a></li></ul></body></html>'
	return c.html(body)
}

fn health(c veb.Ctx) http.Response {
	return c.text('ok')
}

fn main() {
	mut fs := flag.new_flagset('__NAME__')
	fs.string_flag('host', '127.0.0.1', '监听地址（本机拦回环时用 0.0.0.0）')
	fs.int_flag('port', 3000, 'HTTP 端口')
	if !fs.parse_os_args() {
		println(fs.error())
		println(fs.usage_text())
		return
	}
	host := fs.get_string('host')
	port := fs.get_int('port')
	mut app := veb.new_app()
	app.get('/', index)
	app.get('/healthz', health)
	println('listening on http://${host}:${port}')
	veb.run(app, host, port)
}
