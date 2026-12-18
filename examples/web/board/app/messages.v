// 面向开发者/日志的文案（用户可见的界面文案在 `i18n/messages.csv`）。
// 代码里只引用常量，`{...}` 由 fill 系列替换。
module app

// 启动期错误。
pub const msg_no_lib = 'board: sqlite3 library not found (tried: {libs}); pass -lib <path> or set V_SQLITE_DLL'
pub const msg_no_db = 'board: cannot open database `{path}`: {why}'
pub const msg_no_catalog = 'board: cannot load i18n catalog `{path}`: {why}'
pub const msg_no_templates = 'board: cannot load templates: {why}'
pub const msg_bind_failed = 'board: cannot bind {host}:{port}'
pub const msg_user_weak = 'board: admin password too weak (min {min})'

// 请求期错误（写进 4xx/5xx 响应体，不落到页面上）。
pub const msg_bad_id = 'board: bad id `{id}`'
pub const msg_no_post = 'board: post {id} not found'
pub const msg_no_comment = 'board: comment {id} not found'
pub const msg_forbidden = 'board: forbidden: user `{user}` cannot touch {what} {id}'
pub const msg_csrf_failed = 'board: CSRF token missing or invalid'
pub const msg_session_failed = 'board: cannot create session'

// fill1/fill2/fill3 把 `{key}` 换成实参（与 orm/i18n 的同名工具行为一致）。
pub fn fill1(tpl string, k1 string, v1 string) string {
	return tpl.replace('{' + k1 + '}', v1)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2)
}

pub fn fill3(tpl string, k1 string, v1 string, k2 string, v2 string, k3 string, v3 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2).replace('{' + k3 + '}', v3)
}
