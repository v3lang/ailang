// 命令行解析用到的全部文案。代码只引用常量，`{...}` 由 fill 替换。
module flag

pub const msg_unknown = 'flag provided but not defined: -{name}'
pub const msg_missing_value = 'flag needs an argument: -{name}'
pub const msg_bad_int = 'invalid value "{value}" for flag -{name}'
pub const msg_bad_bool = 'invalid boolean value "{value}" for flag -{name}'
pub const msg_empty_name = 'flag name must not be empty'
pub const msg_dup = 'flag redefined: {name}'
pub const msg_bad_syntax = 'bad flag syntax: {arg}'
pub const msg_help = 'show this help'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
