// 自举构建缓存（`selfhost/vcache`）对外的全部文本。
// 代码里只引用常量，不内联字符串，与 `vdriver/messages.v` 的口径一致。
module vcache

// schema 是条目格式版本：格式一变就整体失效，不必逐字段比对。
pub const schema = '1'

// 缓存产物固定叫 main.bin，meta 固定叫 meta.txt：命中判据是 meta 存在且完整。
pub const meta_name = 'meta.txt'
pub const artifact_name = 'main.bin'
pub const kind_exe = 'exe'

pub const dir_fallback = '.cache/build'

pub const msg_stats = 'cache {root}: {count} entries, {bytes} bytes'
pub const msg_cleared = 'cache {root}: removed {count} entries, {bytes} bytes'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
