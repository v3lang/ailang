// static：ETag / 304 / Cache-Control / 类型 / 路径守卫，全部走 veb.dispatch。
import net.http
import os
import static
import veb

fn req_of(method string, target string) http.Request {
	head := method + ' ' + target + ' HTTP/1.1\nHost: x\n\n'
	r, _e := http.parse_request(head)
	return r
}

fn header_of(r http.Response, name string) string {
	for h in r.headers {
		if h.name == name {
			return h.value
		}
	}
	return '-'
}

fn has_etag(r http.Response) string {
	v := header_of(r, 'ETag')
	if v == '-' {
		return 'no'
	}
	if v.len == 18 && v[0..1] == '"' && v[17..18] == '"' {
		return 'yes'
	}
	return 'bad:' + v
}

fn show(label string, r http.Response) {
	println(label + ' status=' + '${r.status}' + ' type=' + header_of(r, 'Content-Type') + ' cc=' + header_of(r, 'Cache-Control') + ' etag=' + has_etag(r) + ' len=' + '${r.body.len}')
}

fn fixture() string {
	root := '.scratch/static_fixture'
	os.mkdir_all(root)
	os.mkdir_all(root + '/sub')
	os.write_file(root + '/index.html', '<h1>home</h1>')
	os.write_file(root + '/app.css', 'body{color:#333}')
	os.write_file(root + '/app.js', 'console.log(1)')
	os.write_file(root + '/data.json', '{"ok":true}')
	os.write_file(root + '/notes.txt', 'plain')
	os.write_file(root + '/sub/page.htm', '<p>sub</p>')
	return root
}

fn main() {
	root := fixture()

	// 纯函数先测：路径归一与守卫
	p1, ok1 := static.resolve(root, '/', 'index.html')
	println('resolve_root ok=' + '${ok1}' + ' path=' + p1)
	p2, ok2 := static.resolve(root, '/sub/./page.htm', 'index.html')
	println('resolve_dot ok=' + '${ok2}' + ' path=' + p2)
	_p3, ok3 := static.resolve(root, '/../secret.txt', 'index.html')
	println('resolve_up ok=' + '${ok3}')
	_p4, ok4 := static.resolve(root, '/a/../../b', 'index.html')
	println('resolve_deep_up ok=' + '${ok4}')
	_p5, ok5 := static.resolve(root, '/C:/win.ini', 'index.html')
	println('resolve_drive ok=' + '${ok5}')
	p6, _ok6 := static.resolve(root, '/sub', 'index.html')
	println('resolve_dir path=' + p6)

	// 类型表
	println('types=' + static.content_type('a.HTML') + '|' + static.content_type('a.css') + '|' + static.content_type('a.mjs') + '|' + static.content_type('a.json') + '|' + static.content_type('a.svg') + '|' + static.content_type('a.bin'))

	// 缓存头
	println('cc0=' + static.cache_control(0, false))
	println('cc600=' + static.cache_control(600, false))
	println('cc600i=' + static.cache_control(600, true))

	// If-None-Match 匹配规则
	println('inm_exact=' + '${static.matches_etag('"abc"', '"abc"')}' + ' weak=' + '${static.matches_etag('W/"abc"', '"abc"')}' + ' list=' + '${static.matches_etag('"x", "abc"', '"abc"')}' + ' star=' + '${static.matches_etag('*', '"abc"')}' + ' none=' + '${static.matches_etag('', '"abc"')}')

	// 路由：/static/*rest
	mut site := static.new_site(root, '/static')
	site.set_cache(600, true)
	mut app := veb.new_app()
	app.get('/static/*rest', static.handler(site))

	r1 := app.dispatch(req_of('GET', '/static/app.css'))
	show('css', r1)
	r2 := app.dispatch(req_of('GET', '/static/data.json'))
	show('json', r2)
	r3 := app.dispatch(req_of('GET', '/static/sub/page.htm'))
	show('htm', r3)
	r4 := app.dispatch(req_of('GET', '/static/missing.css'))
	show('missing', r4)
	r5 := app.dispatch(req_of('GET', '/static/../secret.txt'))
	show('traversal', r5)
	show('unknown_ext', app.dispatch(req_of('GET', '/static/notes.txt')))

	// 条件请求：ETag 来自上一条响应，原样回传应当 304 且无正文
	tag := header_of(r1, 'ETag')
	mut cond := req_of('GET', '/static/app.css')
	cond.headers << http.Header{
		name: 'If-None-Match'
		value: tag
	}
	show('304', app.dispatch(cond))

	mut stale := req_of('GET', '/static/app.css')
	stale.headers << http.Header{
		name: 'If-None-Match'
		value: '"0000000000000000"'
	}
	show('etag_miss', app.dispatch(stale))

	// 内容变了 ETag 就变
	os.write_file(root + '/app.css', 'body{color:#000}')
	r6 := app.dispatch(req_of('GET', '/static/app.css'))
	println('changed etag_differs=' + '${header_of(r6, 'ETag') != tag}' + ' status=' + '${r6.status}')

	// 方法限制
	show('post', app.dispatch(req_of('POST', '/static/app.css')))

	// 索引页：根路径（无 rest）走 prefix 裁剪
	mut rootapp := veb.new_app()
	rootapp.get('/static', static.handler(site))
	show('index', rootapp.dispatch(req_of('GET', '/static')))

	// 清理
	os.rm(root + '/sub/page.htm')
	os.rm(root + '/sub/page.htm')
	os.rm(root + '/index.html')
	os.rm(root + '/app.css')
	os.rm(root + '/app.js')
	os.rm(root + '/data.json')
	os.rm(root + '/notes.txt')
	os.rmdir(root + '/sub')
	os.rmdir(root)
	println('cleaned=' + '${!os.exists(root)}')
}
