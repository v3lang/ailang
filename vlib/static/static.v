// `static`：静态资源处理器（P5 第三项）。
//
// 挂在 `veb` 上的一个 `Handler`：把 URL 映射到磁盘目录，给出 `Content-Type`、
// 强 `ETag`（文件内容的 SHA-256 前 128 位）、`Cache-Control`，并支持
// `If-None-Match` 条件请求回 304。
//
// 明确没做（原因见 docs/stdlib.md 第 21 节）：
//   - **gzip 压缩**：响应正文在运行时是 `char *`，长度靠 `strlen`，正文里出现
//     `\x00` 会被截断；deflate 输出必然含 `\x00`，所以现在发不出压缩体。
//   - **Range 请求**：没有二进制安全的正文通道，切段没有意义。
//   - 目录列表：目录只探测 `index.html`（名字可换），不做列表。
//
// 二进制文件的处理是**显式失败**而不是发半截：读进来的长度和 `os.file_size`
// 不一致就返回 500（`msg_binary`），宁可报错也不给客户端一个被 `\x00` 截断的文件。
module static

import net.http
import os
import strings
import veb

// 默认的目录首页文件名。
pub const default_index = 'index.html'

// 一个站点：磁盘根目录 + URL 前缀。
pub struct Site {
pub mut:
	root      string // 磁盘根目录，不带尾斜杠
	prefix    string // URL 前缀，形如 `/static`（根为 ``）
	max_age   int    // Cache-Control 的 max-age，单位秒
	immutable bool   // 文件名带内容指纹时置 true，加 `immutable`
	index     string // 目录首页文件名，默认 index.html
}

// new_site 建一个站点；root 是磁盘目录，prefix 是 URL 前缀。
pub fn new_site(root string, prefix string) Site {
	mut r := root
	r = strings.replace(r, '\\', '/')
	if r.len > 0 && r[r.len - 1..r.len] == '/' {
		r = r[0..r.len - 1]
	}
	mut p := prefix
	if p.len > 0 && p[p.len - 1..p.len] == '/' {
		p = p[0..p.len - 1]
	}
	if p != '' && p[0..1] != '/' {
		p = '/' + p
	}
	return Site{
		root:    r
		prefix:  p
		max_age: 0
		index:   default_index
	}
}

// set_cache 设缓存策略：max_age 秒；immutable 用于带指纹的文件名。
pub fn (mut s Site) set_cache(max_age int, immutable bool) {
	s.max_age = max_age
	s.immutable = immutable
}

// set_index 换掉目录首页文件名。
pub fn (mut s Site) set_index(name string) {
	s.index = name
}

// handler 返回可挂到 veb 路由上的处理函数。挂在 `<prefix>/*rest` 上时从
// `:rest` 取相对路径；挂在别的路径上时按 `prefix` 前缀裁剪 `c.path`。
pub fn handler(site Site) veb.Handler {
	// 闭包不能直接读模块级常量，先搬到局部再显式捕获。
	text_method := msg_method
	text_binary := msg_binary
	return fn [site, text_method, text_binary] (c veb.Ctx) http.Response {
		mut r := http.Response{}
		if c.method != 'GET' && c.method != 'HEAD' {
			r.status = 405
			r.set_header('Allow', 'GET, HEAD')
			r.set_header('Content-Type', 'text/plain; charset=utf-8')
			r.body = text_method
			return r
		}
		mut rel := ''
		rest := c.param('rest')
		if rest != '' {
			rel = '/' + rest
		} else {
			rel = trim_prefix(c.path, site.prefix)
		}
		path, ok := resolve(site.root, rel, site.index)
		if !ok {
			return not_found()
		}
		if !os.is_file(path) {
			return not_found()
		}
		tag := etag_for(path)
		cc := cache_control(site.max_age, site.immutable)
		if matches_etag(c.header('if-none-match'), tag) {
			r.status = 304
			if tag != '' {
				r.set_header('ETag', tag)
			}
			r.set_header('Cache-Control', cc)
			return r
		}
		body := os.read_file(path)
		size := os.file_size(path)
		if body.len != size {
			r.status = 500
			r.set_header('Content-Type', 'text/plain; charset=utf-8')
			r.body = fill(text_binary, 'path', path)
			return r
		}
		r.status = 200
		r.set_header('Content-Type', content_type(path))
		r.set_header('Cache-Control', cc)
		if tag != '' {
			r.set_header('ETag', tag)
		}
		r.body = body
		return r
	}
}

fn not_found() http.Response {
	mut r := http.Response{}
	r.status = 404
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	r.body = msg_not_found
	return r
}

// trim_prefix 去掉 URL 上的 `prefix`；不匹配就原样返回。
pub fn trim_prefix(path string, prefix string) string {
	if prefix == '' {
		return path
	}
	if path == prefix {
		return '/'
	}
	if path.starts_with(prefix + '/') {
		return path[prefix.len..path.len]
	}
	return path
}

// resolve 把 URL 相对路径映射成磁盘路径。
//
// 规则：`..` 一律拒绝（不做“规范化后还在根里”的宽容处理），空段与 `.` 丢掉，
// 末尾是 `/`（或整段为空）时补 `index`。返回 false 表示请求应给 404。
pub fn resolve(root string, url_path string, index string) (string, bool) {
	rel, ok := clean_rel(url_path)
	if !ok {
		return '', false
	}
	mut path := root
	if rel == '' {
		if index == '' {
			return '', false
		}
		path = root + '/' + index
	} else {
		path = root + '/' + rel
	}
	return path, true
}

// clean_rel 归一 URL 路径：斜杠统一、丢掉空段与 `.`、拒绝 `..` 与带冒号的段
// （Windows 上 `a:stream` 是另一条数据流）。
pub fn clean_rel(url_path string) (string, bool) {
	mut p := strings.replace(url_path, '\\', '/')
	colon := strings.index_of(p, ':')
	if colon >= 0 {
		return '', false
	}
	segs := strings.split(p, '/')
	mut a := []string{}
	for seg in segs {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			return '', false
		}
		a << seg
	}
	return strings.join(a, '/'), true
}

// etag_for 用文件内容的 SHA-256 前 16 个十六进制字符做强 ETag。
// 读不到文件给空串（调用方按“没有 ETag”处理）。
pub fn etag_for(path string) string {
	h := os.file_hash(path)
	if h.len != 64 {
		return ''
	}
	return '"' + h[0..16] + '"'
}

// matches_etag 判断 `If-None-Match` 是否命中。支持 `*`、多值、`W/` 弱比较前缀。
pub fn matches_etag(if_none_match string, tag string) bool {
	raw := strings.trim_space(if_none_match)
	if raw == '' || tag == '' {
		return false
	}
	if raw == '*' {
		return true
	}
	for part in strings.split(raw, ',') {
		one := strings.trim_space(part)
		if one == tag {
			return true
		}
		if one.starts_with('W/') && one[2..one.len] == tag {
			return true
		}
	}
	return false
}

// cache_control 生成缓存头：max_age 为 0 时给 `no-cache`，否则 `public, max-age=N`。
pub fn cache_control(max_age int, immutable bool) string {
	if max_age <= 0 {
		return 'no-cache'
	}
	mut v := 'public, max-age=' + '${max_age}'
	if immutable {
		v = v + ', immutable'
	}
	return v
}

// content_type 按扩展名给类型；认不出来一律 `application/octet-stream`。
// 注意 `os.ext` 返回的是带点的 `.css`，这里先去掉点。
pub fn content_type(path string) string {
	ext := strings.to_lower(os.ext(path))
	mut e := ext
	if e.len > 0 && e[0..1] == '.' {
		e = e[1..e.len]
	}
	if e == 'html' || e == 'htm' {
		return 'text/html; charset=utf-8'
	}
	if e == 'css' {
		return 'text/css; charset=utf-8'
	}
	if e == 'js' || e == 'mjs' {
		return 'text/javascript; charset=utf-8'
	}
	if e == 'json' {
		return 'application/json; charset=utf-8'
	}
	if e == 'svg' {
		return 'image/svg+xml'
	}
	if e == 'txt' {
		return 'text/plain; charset=utf-8'
	}
	if e == 'xml' {
		return 'application/xml; charset=utf-8'
	}
	if e == 'map' {
		return 'application/json; charset=utf-8'
	}
	return 'application/octet-stream'
}
