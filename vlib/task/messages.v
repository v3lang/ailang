// `task` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module task

pub const msg_workers = 'task: worker count {n} is below 1, using 1'
pub const msg_queue = 'task: queue capacity {n} is below 1, using 1'
pub const msg_attempts = 'task: attempts {n} is below 1, using 1'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}
