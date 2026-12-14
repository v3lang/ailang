// selfhost/vsem 的消息目录：与参照实现（vlib/compiler/messages.inc 的 sem 段
// 及前端阶段）逐字对应。
//
// 约定：模板里的占位符用 `{}` 包住名字，由 `fill1`..`fill4` 在调用点填值；
// 错误文案不写进业务代码。
//
// 前缀是两档，照实测的参照行为区分（见 .scratch/probe_sem*.py 的探针结果）：
//   * 声明层与枚举成员的诊断在前端阶段报出，正文不带 `sem: `；
//   * 语义阶段（作用域/可变性/调用/返回）的诊断带 `sem: `。
module vsem

import strings

pub const sem_prefix = 'sem: '

// 前端阶段口径（无前缀）
pub const msg_dup_struct = 'duplicate struct `{name}`'
pub const msg_duplicate_field = 'duplicate field `{struct}.{name}`'
pub const msg_duplicate_enum = 'duplicate enum `{name}`'
pub const msg_enum_empty = 'enum `{name}` has no members'
pub const msg_duplicate_member = 'duplicate enum member `{enum}.{name}`'
pub const msg_enum_value = 'enum value `{enum}.{name}` must be an integer'
pub const msg_enum_member = 'enum `{enum}` has no member `{name}`'
pub const msg_alias_needs_eq = 'type alias `{name}` requires `=`'
pub const msg_alias_cycle = 'cyclic type alias `{name}`'
pub const msg_dup_const = 'duplicate constant `{name}`'

// 语义阶段口径（带 `sem: ` 前缀）
pub const msg_unknown_var = 'unknown variable `{name}`'
pub const msg_dup_var = 'redeclaration of `{name}` in the same scope'
pub const msg_immutable_assign = 'cannot assign to immutable `{name}`'
pub const msg_immutable_mutate = 'cannot mutate immutable `{name}`'
pub const msg_assign_type = 'cannot assign {actual} to `{name}` of type {expected}'
pub const msg_if_cond = 'if condition must be bool, got {type}'
pub const msg_assert_cond = 'assert condition must be bool, got {type}'
pub const msg_assert_msg = 'assert message must be string, got {type}'
pub const msg_for_cond = 'for condition must be bool, got {type}'
pub const msg_forin_vars = 'for-in accepts one or two variables'
pub const msg_return_type = 'cannot return {actual} from {expected} function'
pub const msg_return_missing = 'function must return {type}'
pub const msg_missing_return_body = 'missing return in function returning {type}'
pub const msg_loop_control = '`{kind}` outside a loop'
pub const msg_unknown_fn = 'unknown function `{name}`'
pub const msg_arity = '`{name}` expects {arity} argument(s), got {actual}'
pub const msg_arity_min = '`{name}` expects at least {arity} argument(s), got {actual}'
pub const msg_arg_type = 'argument `{name}` expects {expected}, got {actual}'
pub const msg_alias_unknown = 'unknown type `{name}` in alias `{alias}`'
pub const msg_method_arity = 'method `{struct}.{name}` expects {arity} argument(s), got {actual}'
pub const msg_bad_receiver = 'cannot call method `{name}` on {type}'
pub const msg_immutable_field = 'cannot assign to immutable field {struct}.{field}'
pub const msg_assign_target = 'assignment target is not a variable, field or index'

pub fn fill1(tmpl string, k1 string, v1 string) string {
	return strings.replace(tmpl, '{' + k1 + '}', v1)
}

pub fn fill2(tmpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill1(fill1(tmpl, k1, v1), k2, v2)
}

pub fn fill3(tmpl string, k1 string, v1 string, k2 string, v2 string, k3 string, v3 string) string {
	return fill1(fill2(tmpl, k1, v1, k2, v2), k3, v3)
}

pub fn fill4(tmpl string, k1 string, v1 string, k2 string, v2 string, k3 string, v3 string, k4 string, v4 string) string {
	return fill1(fill3(tmpl, k1, v1, k2, v2, k3, v3), k4, v4)
}
