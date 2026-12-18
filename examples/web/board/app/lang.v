// 语言协商与文案注入：一次请求选一种语言，页面需要的全部文案先算成 JSON 对象 `L`。
//
// 优先级：`?lang=` > cookie `vlang_lang` > `Accept-Language` > `zh`。
// 模板引擎不认识函数调用，所以「页面要显示哪句话」必须在 Go 侧算完再塞进去。
module app

import i18n
import json
import strings
import veb

// lang_cookie 记住用户手选的语言；与 `vlib/auth` 的会话 cookie 无关。
pub const lang_cookie = 'vlang_lang'

// lang_of 按优先级挑语言；任何一种都不可用时退回 `zh`。
pub fn lang_of(store Store, c veb.Ctx) string {
	q := strings.trim_space(c.query_param('lang'))
	if known_lang(store, q) {
		return q
	}
	ck := strings.trim_space(c.cookie(lang_cookie))
	if known_lang(store, ck) {
		return ck
	}
	picked := i18n.negotiate(c.header('accept-language'), store.langs, 'zh')
	if known_lang(store, picked) {
		return picked
	}
	return 'zh'
}

// known_lang 判断某个 locale 是否在表里（空串与大小写都按不支持处理）。
fn known_lang(store Store, lang string) bool {
	if lang == '' {
		return false
	}
	return store.cat.has_locale(lang)
}

// lang_cookie_value 给「用户手选了语言」的请求生成 Set-Cookie；没手选返回空串。
// 支持哪些语言由调用方传进来，避免在这里硬编码。
pub fn lang_cookie_value(req_url string, langs []string) string {
	q := strings.trim_space(query_value(req_url, 'lang'))
	if !in_list(langs, q) {
		return ''
	}
	return lang_cookie + '=' + q + '; Path=/; Max-Age=31536000; SameSite=Lax'
}

// in_list 判断列表里有没有这个字符串（空串永远算没有）。
pub fn in_list(items []string, s string) bool {
	if s == '' {
		return false
	}
	mut i := 0
	for i < items.len {
		if items[i] == s {
			return true
		}
		i = i + 1
	}
	return false
}

// query_value 从 URL 里取一个查询参数的原值（未解码）；找不到给空串。
fn query_value(url string, name string) string {
	at := strings.index_of(url, '?')
	if at < 0 {
		return ''
	}
	raw := url[at + 1..]
	pairs := raw.split('&')
	mut i := 0
	for i < pairs.len {
		p := pairs[i]
		sep := strings.index_of(p, '=')
		if sep > 0 {
			if p[0..sep] == name {
				return p[sep + 1..]
			}
		}
		i = i + 1
	}
	return ''
}

// lang_url 是语言切换链接：保留当前 `q`（不保留页码，换语言回第一页更直观）。
pub fn lang_url(c veb.Ctx, lang string) string {
	q := query_value(c.req.url, 'q')
	if q == '' {
		return '?lang=' + lang
	}
	return '?lang=' + lang + '&q=' + q
}

// label_keys 是 `L` 对象里的全部键，顺序即生成顺序（与 CSV 的 key 一一对应）。
fn label_keys() []string {
	return [
		'nav_home', 'nav_new_post', 'nav_admin', 'nav_login', 'nav_register', 'nav_logout',
		'nav_lang_zh', 'nav_lang_en',
		'list_title', 'list_search_ph', 'list_search', 'list_clear', 'list_total', 'list_empty',
		'list_empty_cta', 'list_prev', 'list_next', 'list_comments',
		'post_new', 'post_edit', 'post_title_label', 'post_body_label', 'post_save',
		'post_cancel', 'post_delete', 'post_back', 'post_by', 'post_updated',
		'post_comment_label', 'post_comment_btn', 'post_comments', 'post_no_comments',
		'post_comment_by',
		'auth_login_title', 'auth_register_title', 'auth_name', 'auth_pass', 'auth_login_btn',
		'auth_register_btn', 'auth_no_account', 'auth_have_account', 'auth_bad',
		'auth_tip_name', 'auth_tip_pass',
		'admin_title', 'admin_users', 'admin_posts', 'admin_comments', 'admin_role',
		'admin_joined', 'admin_count', 'admin_deny', 'admin_stats',
		'admin_role_admin', 'admin_role_user',
		'err_title_required', 'err_body_required', 'err_forbidden', 'err_not_found',
		'err_name_invalid', 'err_pass_short', 'err_name_taken',
	]
}

// labels_value 生成当前语言的整份文案表；模板里写 `@L.nav_home` 这样取值。
pub fn labels_value(store Store, lang string) json.Value {
	mut o := json.empty_object()
	keys := label_keys()
	mut i := 0
	for i < keys.len {
		o.set(keys[i], json.of_string(store.cat.tr(lang, keys[i])))
		i = i + 1
	}
	return o
}

// msg_of 取一条文案再按位置参数替换 `{0}`、`{1}`…（i18n.tr_args 的薄包装）。
pub fn msg_of(store Store, lang string, key string, args []string) string {
	return store.cat.tr_args(lang, key, args)
}

// stamp_text 把毫秒时间戳写成 `YYYY-MM-DD HH:MM`（UTC）。
// 本子集的 time 只有 unix/mono，没有日期格式化，这里用 days-from-civil 的逆向算法自己算。
pub fn stamp_text(ms i64) string {
	if ms <= 0 {
		return '-'
	}
	sec := ms / 1000
	days := sec / 86400
	rem := sec - days * 86400
	z := days + 719468
	era := z / 146097
	doe := z - era * 146097
	yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
	y := yoe + era * 400
	mut yyyy := y
	doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	mp := (5 * doy + 2) / 153
	d := doy - (153 * mp + 2) / 5 + 1
	mut m := mp + 3
	if mp >= 10 {
		m = mp - 9
	}
	if m <= 2 {
		yyyy = yyyy + 1
	}
	return '${yyyy}' + '-' + pad2(int(m)) + '-' + pad2(int(d)) + ' ' + pad2(int(rem / 3600)) + ':' + pad2(int((rem % 3600) / 60))
}

// pad2 把 0..99 补成两位。
fn pad2(n int) string {
	if n < 10 {
		return '0' + '${n}'
	}
	return '${n}'
}
