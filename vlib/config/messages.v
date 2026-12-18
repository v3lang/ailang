// `config` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module config

pub const msg_file_missing = 'config: file not found: {path}'
pub const msg_dir_missing = 'config: config directory not found: {path}'
pub const msg_secret_empty = 'config: secret file is empty: {path}'
pub const msg_line_no_equal = 'config: line {line} has no "=": {text}'
pub const msg_line_empty_key = 'config: line {line} has an empty key: {text}'
pub const msg_line_bad_key = 'config: line {line} has an invalid key "{text}"'
pub const msg_missing_keys = 'config: env {env} is missing required keys: {keys}'
pub const msg_env_unknown = 'config: unknown environment "{env}", expected one of: {known}'
pub const msg_prod_no_secret = 'config: env {env} requires a non-empty {key}'
pub const msg_secret_short = 'config: {key} is too short ({len} chars, need >= 32)'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}
