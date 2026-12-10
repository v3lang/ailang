// 模块加载器（`vlib/compiler/modules.py` 的 V 重写）用到的全部诊断文本。
// 文本与 `vlib/compiler/messages.inc` 的 msg_module_* 保持一致，集中在本文件，
// 代码里只引用常量，不内联字符串。
module vmodules

pub const msg_entry_main = 'entry file must declare `module main`'
pub const msg_nomain = 'no fn main() found'
pub const msg_missing = 'module `{name}` not found under search roots'
pub const msg_empty = 'module `{name}` has no .v files'
pub const msg_mixed = 'module `{name}`: file `{file}` declares module `{actual}`'
pub const msg_cycle = 'cyclic module import: {chain}'
pub const msg_private_fn = 'module `{module}`: function `{name}` is not pub'
pub const msg_private_struct = 'module `{module}`: struct `{name}` is not pub'
pub const msg_private_enum = 'module `{module}`: enum `{name}` is not pub'
pub const msg_private_type = 'module `{module}`: type `{name}` is not pub'
pub const msg_private_const = 'module `{module}`: constant `{name}` is not pub'
pub const msg_private_interface = 'interface `{name}` in module {module} is private'
pub const msg_not_imported = 'module `{name}` is not imported'
pub const msg_dup_decl = 'duplicate declaration `{name}` in module `{module}`'
pub const msg_dup_alias = 'duplicate module alias `{name}`'
pub const msg_vmod = 'v.mod: missing `Module { name: ... }`'
pub const msg_vmod_name = 'v.mod: module name is empty'
pub const msg_parse = 'parse error: '

// fill 用 name=value 的形式替换 `{key}` 占位符；占位符以外的花括号不参与替换。
pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}