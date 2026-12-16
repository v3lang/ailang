// `orm` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module orm

pub const msg_no_search_columns = 'orm: search needs at least one column'
pub const msg_migrate_failed = 'orm: migration {version} ({name}) failed: {why}'
pub const msg_pool_empty = 'orm: no free connection'
pub const msg_pool_open = 'orm: cannot open {path}: {why}'
pub const msg_pool_range = 'orm: connection {index} out of range'
pub const msg_update_empty = 'orm: update needs at least one column'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2)
}

pub fn fill3(tpl string, k1 string, v1 string, k2 string, v2 string, k3 string, v3 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2).replace('{' + k3 + '}', v3)
}
