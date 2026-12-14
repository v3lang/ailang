// 最小 HTTP 服务端示例：三条路由（纯文本、JSON、Set-Cookie）+ 查询/表单取值。
//
// 跑法：`python vlib/compiler/vcc.py examples/features/http_server.v -o http_server.exe --cc tcc`
// 然后 `http_server.exe`，浏览器打开 http://127.0.0.1:19420/hello 。
// 端口用 19420，避开测试里的 19091/19092。
import net.http

// 路由就放在处理器的字段/分支里；结构体实现 `handle` 即满足 `http.Handler`。
struct Router {}

pub fn (r Router) handle(req http.Request) http.Response {
	mut res := http.Response{}
	path := req.path()
	if path == '/hello' {
		res.text('hello from vlang http server\n')
		return res
	}
	if path == '/json' {
		res.json('{"ok":true,"server":"vlang"}')
		return res
	}
	if path == '/cookie' {
		res.text('cookie set\n')
		res.cookie('sid', 'abc123', '/')
		return res
	}
	if path == '/echo' {
		res.json('{"name":"' + req.query_param('name') + '","form":"' + req.form_param('name') + '"}')
		return res
	}
	res.not_found()
	return res
}

fn main() {
	s := http.serve('0.0.0.0', 19420)
	if !s.ok() {
		println('listen failed: ' + s.err)
		return
	}
	println('listening on 19420')
	s.run(Router{})
}
