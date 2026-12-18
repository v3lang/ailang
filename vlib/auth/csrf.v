// CSRF：会话自带一个 token，表单以隐藏字段回传，写操作前比对。
//
// 令牌跟着会话走（不是全局令牌），所以换会话就换 token；比较走 `safe_equal`
// 恒定工作量，避免按字节时序泄漏。也接受 `X-CSRF-Token` 头，方便 JSON 接口。
module auth

import crypto.rand
import net.http
import strings

pub const csrf_field_name = '_csrf'
pub const csrf_header_name = 'X-CSRF-Token'

// new_csrf 生成一个新令牌（16 字节随机 → 32 个 hex 字符）。
pub fn new_csrf() string {
	return rand.hex(16)
}

// csrf_ok 比对会话令牌与请求令牌；任一侧为空直接 false。
pub fn csrf_ok(expected string, got string) bool {
	if expected == '' || got == '' {
		return false
	}
	return safe_equal(expected, got)
}

// csrf_of 取请求里的令牌：优先头，其次 urlencoded 表单字段。
pub fn csrf_of(req http.Request) string {
	t := strings.trim_space(req.header(csrf_header_name))
	if t != '' {
		return t
	}
	return strings.trim_space(req.form_param(csrf_field_name))
}

// csrf_input 生成表单里的隐藏输入框。令牌是 hex，正文无需再转义。
pub fn csrf_input(token string) string {
	return '<input type="hidden" name="' + csrf_field_name + '" value="' + token + '">'
}
