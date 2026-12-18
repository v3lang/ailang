// `auth` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module auth

pub const msg_password_weak = 'auth: password needs at least {min} characters'
pub const msg_password_format = 'auth: stored password hash has an unknown format'
pub const msg_session_no_db = 'auth: session store has no open database'
pub const msg_session_table = 'auth: cannot create session table: {why}'
pub const msg_cookie_name = 'auth: cookie name must be a token: {name}'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2)
}
