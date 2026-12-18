// HTTP 服务端里不碰 socket 的那一半：请求解析、参数/头/Cookie 取值、响应拼装、
// 类型与状态文本、静态文件 404。整套都是纯函数，所以能在没有回环的环境里跑。
import net.http

fn main() {
	head := 'GET /hello?name=ali&x=1 HTTP/1.1\nHost: example.com\nCookie: sid=abc; theme=dark\n\n'
	req, err := http.parse_request(head)
	println('parse_err=[' + err + ']')
	println('method=' + req.method + ' proto=' + req.proto)
	println('path=' + req.path())
	println('query=' + req.query())
	println('name=' + req.query_param('name') + ' x=' + req.query_param('x') + ' none=[' + req.query_param('nope') + ']')
	println('cookie=' + req.cookie('theme') + ' first=' + req.cookie('sid') + ' none=[' + req.cookie('nope') + ']')
	println('host=' + req.header('host') + ' upper=' + req.header('HOST'))
	println('cl=[' + req.header('content-length') + ']')

	post_head := 'POST /echo HTTP/1.1\nContent-Type: application/x-www-form-urlencoded\nContent-Length: 13\n\n'
	preq, perr := http.parse_request(post_head)
	mut form := http.Request{}
	form = preq
	form.body = 'name=bo&n=42'
	println('post_err=[' + perr + '] wanted=' + '${form.body_wanted}')
	println('form=' + form.form_param('name') + ' n=' + form.form_param('n') + ' none=[' + form.form_param('zz') + ']')
	// 表单值的解码：`+` 当空格、`%XX` 按 UTF-8 合成码点、非法转义原样留着。
	form.body = 'name=Bo+Li&q=%E6%A8%A1%E6%9D%BF&e=%F0%9F%98%80'
	println('form_plus=[' + form.form_param('name') + '] cn=[' + form.form_param('q') + '] emoji=[' + form.form_param('e') + ']')
	println('decode=' + http.url_decode('a+b%20c%21') + ' bad=' + http.url_decode('a%zz%4') + ' pct[' + http.url_decode('%') + ']')
	plain_head := 'POST /echo HTTP/1.1\nContent-Type: text/plain\nContent-Length: 7\n\n'
	plreq, _plerr := http.parse_request(plain_head)
	mut pl := http.Request{}
	pl = plreq
	pl.body = 'name=bo'
	println('form_nonurlencoded=[' + pl.form_param('name') + ']')

	bad, bad_err := http.parse_request('BROKEN\n\n')
	println('bad_err=' + bad_err + ' method=[' + bad.method + ']')
	line_bad, line_err := http.parse_request('GET /only-method HTTP/1.1 extra\n\n')
	println('two_space_err=[' + line_err + '] url=' + line_bad.url)
	_hdr_bad, hdr_err := http.parse_request('GET / HTTP/1.1\nNoColonHere\n\n')
	println('header_err=' + hdr_err)
	empty, empty_err := http.parse_request('')
	println('empty_err=' + empty_err + ' ok=' + '${empty.ok()}')

	println('status=' + http.status_text(200) + '|' + http.status_text(204) + '|' + http.status_text(302)
		+ '|' + http.status_text(404) + '|' + http.status_text(500) + '|' + http.status_text(418))
	println('types=' + http.content_type_of('a.HTML') + ' ' + http.content_type_of('b.CSS')
		+ ' ' + http.content_type_of('c.png') + ' ' + http.content_type_of('d.csv')
		+ ' ' + http.content_type_of('e.unknown'))
	println('path_of=' + http.path_of('/a/b?c=1') + ' ' + http.path_of('/') + ' ' + http.path_of(''))
	println('param=' + http.param_of('a=1&b=2&c', 'b') + ' [' + http.param_of('a=1', 'c') + ']')

	mut ok := http.Response{}
	ok.json('{"a":1}')
	println('---json---')
	println(http.response_text(ok).replace('\r\n', '\\r\\n'))
	mut missing := http.Response{}
	missing.not_found()
	println('---404---')
	println(http.response_text(missing).replace('\r\n', '\\r\\n'))
	println('---400---')
	println(http.response_text(http.error_response(400, 'boom')).replace('\r\n', '\\r\\n'))
	mut redir := http.Response{}
	redir.redirect('/login')
	println('redirect=' + http.response_text(redir).replace('\r\n', '\\r\\n'))
	mut ck := http.Response{}
	ck.text('ok')
	ck.cookie('a', '1', '/')
	ck.cookie('b', '2', '/x')
	println('two_cookies=' + http.response_text(ck).replace('\r\n', '\\r\\n'))

	st := http.static_response('no_such_dir', '/features/x.v')
	println('static_status=' + '${st.status}' + ' body=' + st.body)
	println('static_type=' + http.content_type_of('examples/features/http_server.v'))
	miss := http.static_response('examples', '/no/such/file.txt')
	println('static_missing=' + '${miss.status}' + ' body=' + miss.body)
	escape := http.static_response('no_such_dir', '/../../README.md')
	println('static_escape=' + '${escape.status}')
}

