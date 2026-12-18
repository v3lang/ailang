// 模板数据（`json.Value`）与几个小工具：分页、URL 编码。
// 模板引擎不认识函数调用，所以「页面需要什么」必须先在 Go 侧算好塞进 JSON。
module app

import flag
import json
import orm
import strings

// contact_value 把一行包成模板里的 `c` 对象。
pub fn contact_value(r orm.Row) json.Value {
	mut o := json.empty_object()
	o.set('id', json.of_int(r.id()))
	o.set('name', json.of_string(r.text('name')))
	o.set('phone', json.of_string(r.text('phone')))
	o.set('email', json.of_string(r.text('email')))
	o.set('note', json.of_string(r.text('note')))
	return o
}

// list_value 是列表页的数据：行 + 搜索词 + 分页状态 + 当前用户/CSRF。
pub fn list_value(rows []orm.Row, q string, page int, pages int, total int, user string, csrf string) json.Value {
	mut v := json.empty_object()
	v.set('title', json.of_string(msg_title_list))
	v.set('user', json.of_string(user))
	v.set('has_user', json.of_bool(user != ''))
	v.set('csrf', json.of_string(csrf))
	v.set('q', json.of_string(q))
	v.set('page', json.of_int(page))
	v.set('pages', json.of_int(pages))
	v.set('total', json.of_int(total))
	v.set('empty', json.of_bool(total == 0))
	v.set('has_rows', json.of_bool(rows.len > 0))
	v.set('has_prev', json.of_bool(page > 1))
	v.set('has_next', json.of_bool(page < pages))
	v.set('prev_url', json.of_string(page_url(q, page - 1)))
	v.set('next_url', json.of_string(page_url(q, page + 1)))
	mut items := json.empty_array()
	mut i := 0
	for i < rows.len {
		items.push(contact_value(rows[i]))
		i = i + 1
	}
	v.set('contacts', items)
	return v
}

// form_value 是新建/编辑共用的表单数据。`id` 为 0 表示新建。
pub fn form_value(row orm.Row, id int, heading string, action string, button string, err string, user string, csrf string) json.Value {
	mut v := json.empty_object()
	v.set('title', json.of_string(heading))
	v.set('user', json.of_string(user))
	v.set('has_user', json.of_bool(user != ''))
	v.set('csrf', json.of_string(csrf))
	v.set('heading', json.of_string(heading))
	v.set('action', json.of_string(action))
	v.set('button', json.of_string(button))
	v.set('name', json.of_string(row.text('name')))
	v.set('phone', json.of_string(row.text('phone')))
	v.set('email', json.of_string(row.text('email')))
	v.set('note', json.of_string(row.text('note')))
	v.set('has_error', json.of_bool(err != ''))
	v.set('error', json.of_string(err))
	return v
}

// page_of 解析 `?page=`，非法或越界一律当第 1 页。
pub fn page_of(raw string) int {
	n, ok := flag.parse_int(raw)
	if !ok || n < 1 {
		return 1
	}
	return n
}

// page_count 总页数，最少 1 页（空列表也显示「第 1 / 1 页」）。
pub fn page_count(total int, size int) int {
	if total <= 0 || size <= 0 {
		return 1
	}
	n := (total + size - 1) / size
	if n < 1 {
		return 1
	}
	return n
}

// page_url 拼分页链接；`q` 按 URL 规则编码，等服务端自己解回来。
pub fn page_url(q string, page int) string {
	if q == '' {
		return '/?page=' + '${page}'
	}
	return '/?q=' + url_encode(q) + '&page=' + '${page}'
}

// url_encode 只保留 unreserved 字符，其余按 UTF-8 字节写成 `%XX`。
pub fn url_encode(s string) string {
	digits := '0123456789ABCDEF'
	mut b := strings.new_builder(s.len + 8)
	mut i := 0
	for i < s.len {
		ch := strings.byte_at(s, i)
		if (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 45 || ch == 95 || ch == 46 || ch == 126 {
			b.write_string(s[i..i + 1])
		} else {
			hi := (ch / 16) % 16
			lo := ch % 16
			b.write_string('%')
			b.write_string(digits[hi..hi + 1])
			b.write_string(digits[lo..lo + 1])
		}
		i = i + 1
	}
	return b.str()
}

// url_decode 解 `%XX` 与 `+`（`+` 当空格）。
pub fn url_decode(s string) string {
	mut b := strings.new_builder(s.len)
	mut i := 0
	for i < s.len {
		ch := s[i..i + 1]
		if ch == '%' && i + 2 < s.len {
			hi := hex_val(s[i + 1..i + 2])
			lo := hex_val(s[i + 2..i + 3])
			if hi >= 0 && lo >= 0 {
				b.write_string(strings.from_codepoint(hi * 16 + lo))
				i = i + 3
				continue
			}
		}
		if ch == '+' {
			b.write_string(' ')
		} else {
			b.write_string(ch)
		}
		i = i + 1
	}
	return b.str()
}

fn hex_val(ch string) int {
	c := strings.byte_at(ch, 0)
	if c >= 48 && c <= 57 {
		return c - 48
	}
	if c >= 65 && c <= 70 {
		return c - 55
	}
	if c >= 97 && c <= 102 {
		return c - 87
	}
	return -1
}
