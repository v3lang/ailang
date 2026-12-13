// 日志模块的固定文案：级别名只在这里出现一次，代码里引用常量。
// 行格式与时间格式在 log.v 里组装，不属于「用户可见错误文案」。
module log

pub const label_debug = 'DEBUG'
pub const label_info = 'INFO'
pub const label_warn = 'WARN'
pub const label_error = 'ERROR'
