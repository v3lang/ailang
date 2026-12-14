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
pub const msg_sem_fn_arg = 'argument {index} of `{name}` expects {expected}, got {actual}'
pub const msg_alias_unknown = 'unknown type `{name}` in alias `{alias}`'
pub const msg_method_arity = 'method `{struct}.{name}` expects {arity} argument(s), got {actual}'
pub const msg_method_arity_min = 'method `{struct}.{name}` expects at least {arity} argument(s), got {actual}'
pub const msg_bad_receiver = 'cannot call method `{name}` on {type}'
pub const msg_immutable_field = 'cannot assign to immutable field {struct}.{field}'
pub const msg_assign_target = 'assignment target is not a variable, field or index'

// ---- S2：容器、方法、枚举、比较、匹配、可选、多返回值、泛型、闭包、嵌入 ----
pub const msg_sem_numeric = 'numeric operands required, got {left} and {right}'
pub const msg_sem_bool_operands = '`{op}` operands must be bool, got {type}'
pub const msg_sem_not_bool = '`!` operand must be bool, got {type}'
pub const msg_sem_unary_numeric = '`-` operand must be numeric, got {type}'
pub const msg_sem_not_numeric = 'cannot increment non-numeric `{name}`'
pub const msg_sem_len_type = 'len() requires a string, array or map, got {type}'
pub const msg_sem_forin_type = 'cannot iterate over {type}'
pub const msg_sem_shift_type = 'shift requires integer operands, got {left} and {right}'
pub const msg_sem_enum_op = 'operator `{op}` is not supported for enum {enum}'
pub const msg_sem_enum_method = 'enum {enum} has no method `{name}`'
pub const msg_sem_struct_cmp = 'struct {type} does not support `{op}` comparison'
pub const msg_sem_array_append_mut = 'array append requires a mutable array'
pub const msg_sem_array_append_elem = 'array append value type mismatch'
pub const msg_sem_array_method = 'array has no method `{name}`'
pub const msg_sem_push_type = '.push requires an array, got {type}'
pub const msg_sem_array_index = 'array index must be an integer'
pub const msg_sem_sort_mut = 'array.sort requires a mutable array'
pub const msg_sem_sort_type = 'cannot sort values of type {type}'
pub const msg_sem_fixed_append = 'cannot append to fixed array {type}'
pub const msg_sem_fixed_len = 'fixed array [{length}]{elem} expects {length} element(s), got {actual}'
pub const msg_sem_typed_array_elem = 'typed array element expects {expected}, got {actual}'
pub const msg_sem_map_key = 'map key must be {expected}, got {actual}'
pub const msg_sem_map_value_assign = 'cannot assign {actual} to map value {expected}'
pub const msg_sem_map_delete_mut = 'map.delete requires a mutable map'
pub const msg_sem_map_method = 'map has no method `{name}`'
pub const msg_sem_map_arity = 'map method `{name}` expects {arity} argument(s), got {actual}'
pub const msg_sem_struct_no_method = 'struct {struct} has no method `{name}`'
pub const msg_sem_string_method = 'string has no method `{name}`'
pub const msg_sem_string_arity = 'string.{name} expects {arity} argument(s), got {actual}'
pub const msg_sem_string_arg = 'string.{name} argument expects {expected}, got {actual}'
pub const msg_sem_method_arg = 'method `{struct}.{name}` argument `{param}` expects {expected}, got {actual}'
pub const msg_sem_mut_receiver = 'mut method `{struct}.{name}` requires a mutable receiver'
pub const msg_sem_method_value_mut = 'cannot take a method value from mutable receiver method `{name}`'
pub const msg_sem_method_value_ptr = 'cannot take a method value from pointer receiver method `{name}` on an immutable receiver'
pub const msg_sem_dup_field_init = 'duplicate field `{field}` in struct literal {struct}'
pub const msg_sem_struct_arity = 'struct `{struct}` literal expects {expected} field(s), got {actual}'
pub const msg_sem_field_type = 'field {struct}.{field} expects {expected}, got {actual}'
pub const msg_sem_field_assign = 'cannot assign {actual} to `{parent}.{field}` of type {expected}'
pub const msg_sem_unknown_struct = 'unknown struct `{name}`'
pub const msg_sem_unknown_enum = 'unknown enum `{name}`'
pub const msg_sem_ambiguous_field = 'ambiguous field `{field}` in {struct}'
pub const msg_sem_embed_cycle = 'embedded struct cycle: {path}'
pub const msg_sem_embed_type = 'embedded field `{field}` of {struct} is not a struct'
pub const msg_sem_iface_impl = 'struct {struct} does not implement interface {interface}'
pub const msg_sem_iface_zero = 'interface {interface} has no zero value; declare it with an initializer'
pub const msg_sem_interface_method = 'interface {interface} has no method `{name}`'
pub const msg_sem_private_method = 'method `{name}` of {struct} is private to module {module}'
pub const msg_sem_private_field = 'field `{field}` of {struct} is private to module {module}'
pub const msg_const_var = 'constant `{name}` cannot reference variable `{var}`'
pub const msg_const_call = 'constant `{name}` cannot call `{fn}`'
pub const msg_const_cycle = 'cyclic constant definition: {chain}'
pub const msg_const_type = 'constant `{name}` has unsupported type `{type}`'
pub const msg_default_param = 'default value of `{param}` may not reference parameter `{other}`'
pub const msg_default_value = '`{name}` has default or variadic parameters; it cannot be used as a function value'
pub const msg_sem_fn_needs_targs = 'generic function `{name}` needs explicit type arguments to be used as a value'
pub const msg_sem_not_callable = '`{type}` is not callable'
pub const msg_sem_lambda_param = 'lambda parameter `{name}` needs a type annotation'
pub const msg_sem_capture_unknown = 'closure captures unknown variable `{name}`'
pub const msg_sem_capture_missing = '`{name}` must be explicitly listed as inherited variable to be used inside a closure'
pub const msg_opt_none_cmp = '`none` can only be compared with an `?T` value'
pub const msg_opt_none_return = '`none` can only be returned from an `?T` function; use `error(...)` for `!T`'
pub const msg_opt_error = 'cannot return error from {expected} function'
pub const msg_opt_kind = 'cannot propagate `{actual}` from a `{expected}` function'
pub const msg_opt_propagate = '`{kind}` can only be used inside a `{kind}T` function'
pub const msg_opt_not_optional = '`{kind}` requires an optional expression, got {type}'
pub const msg_opt_or_type = '`or` fallback must be {expected}, got {actual}'
pub const msg_sem_void_return = 'void function cannot return a value'
pub const msg_mret_context = 'multi-return call must be assigned to multiple variables'
pub const msg_mret_arity = 'call returns {count} values, {names} names given'
pub const msg_mret_return = 'return needs {count} values for `{type}`'
pub const msg_mret_type = 'multi-return value {index} is {actual}, expected {expected}'
pub const msg_mret_value = 'multi-return function `{name}` is not a first-class value'
pub const msg_mret_main = '`main` cannot return multiple values'
pub const msg_sum_not_sum = '`{type}` is not a sum type; `is`/`as` are only valid on sum types'
pub const msg_sum_not_variant = '`{variant}` is not a member of sum type `{type}`'
pub const msg_sum_ctor = '`{type}(x)` expects a member of `{type}`, got `{variant}`'
pub const msg_sum_arity = 'sum type `{type}` constructor takes exactly one value'
pub const msg_match_pattern = 'match: pattern `{pattern}` is not valid for `{type}`'
pub const msg_match_sum_pattern = 'match on sum type `{type}` requires a member name, got `{pattern}`'
pub const msg_match_else = 'match expression requires `else` for `{type}`'
pub const msg_match_else_pos = 'match: `else` must be the last branch'
pub const msg_match_empty = 'match has no branches'
pub const msg_match_dup = 'match: duplicate pattern `{pattern}`'
pub const msg_match_enum_missing = 'match: enum `{enum}` is not exhaustive; missing `{member}`'
pub const msg_match_sum_missing = 'match: sum type `{type}` is not exhaustive; missing `{variant}`'
pub const msg_match_branch_type = 'match: branch type `{actual}` is not compatible with `{expected}`'
pub const msg_match_expr_body = 'match expression branch must contain a single expression'
pub const msg_match_expr_subject = 'match expression subject must be a variable, field, index, literal or enum value'
pub const msg_defer_scope = 'defer is only allowed directly in a function body'
pub const msg_defer_control = '`{kind}` is not allowed inside defer'
pub const msg_generic_arity = '`{name}` expects {arity} type argument(s), got {actual}'
pub const msg_generic_infer = 'cannot infer type parameter `{name}` of `{fn}`'
pub const msg_generic_not_fn = '`{name}` is not a generic function'
pub const msg_sem_ctif_context = 'unexpected generic variable `{name}` in non-generic function `{fn}`'
pub const msg_ffi_type = 'unsupported C FFI type `{type}`'
pub const msg_spread_nonvariadic = '`...` is only allowed in calls to variadic functions'
pub const msg_spread_not_array = '`...` needs an array argument, got {actual}'
pub const msg_spread_position = '`...` is only allowed on the last argument'
pub const msg_unsafe_ptr = '`{name}`: pointer conversions are only allowed inside an unsafe block'
pub const msg_unsafe_operand = '`{name}` expects an integer or a pointer, got `{type}`'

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

pub fn fill5(tmpl string, k1 string, v1 string, k2 string, v2 string, k3 string, v3 string, k4 string, v4 string, k5 string, v5 string) string {
	return fill1(fill4(tmpl, k1, v1, k2, v2, k3, v3, k4, v4), k5, v5)
}
