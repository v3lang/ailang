module config

import os
import strings

// new_settings 用真实环境变量构造快照；`prefix` 为空时取 `app` 的大写形式。
pub fn new_settings(app string, env string, prefix string) Settings {
	return new_settings_with(app, env, prefix, os.getenv)
}

// new_settings_with 允许注入环境变量读取器 —— 用例靠它模拟 `APP_PORT=9000`，
// 不必依赖测试进程的真实环境。
pub fn new_settings_with(app string, env string, prefix string, getenv fn (string) string) Settings {
	mut p := strings.to_upper(strings.trim_space(prefix))
	if p == '' {
		p = strings.to_upper(strings.trim_space(app))
	}
	return Settings{
		app:       app
		env:       env_name(env)
		prefix:    p
		getenv:    getenv
		defaults:  []Pair{}
		entries:   []Pair{}
		overrides: []Pair{}
		loaded:    []string{}
	}
}

// env_name 归一化环境名：空串按 `dev` 处理，其余转小写。
pub fn env_name(raw string) string {
	e := strings.to_lower(strings.trim_space(raw))
	if e == '' {
		return 'dev'
	}
	return e
}

// environments 是本编译器约定支持的部署档位。
pub fn environments() []string {
	return ['dev', 'prod', 'test']
}

// env_known 判断环境名是否在约定档位内；自定义档位（如 `staging`）也能用，
// 只是 `validate` 会给出提示。
pub fn env_known(raw string) bool {
	e := env_name(raw)
	list := environments()
	mut i := 0
	for i < list.len {
		if list[i] == e {
			return true
		}
		i++
	}
	return false
}

// env_var 把配置键映射成环境变量名：`db.host` + 前缀 `APP` -> `APP_DB_HOST`。
pub fn env_var(s Settings, key string) string {
	k := strings.replace(strings.replace(key, '.', '_'), '-', '_')
	if s.prefix == '' {
		return strings.to_upper(k)
	}
	return s.prefix + '_' + strings.to_upper(k)
}

// recent_file 返回最后加载的文件路径，没加载过则为 '-'（summary 用）。
pub fn (s Settings) recent_file() string {
	if s.loaded.len == 0 {
		return '-'
	}
	return s.loaded[s.loaded.len - 1]
}

// --- 分层写入：每次返回新快照 -------------------------------------------------

pub fn (s Settings) with_default(key string, value string) Settings {
	return rebuild(s, push_pair(s.defaults, Pair{
		key:   key
		value: value
	}), s.entries, s.overrides, s.loaded)
}

pub fn (s Settings) with_defaults(pairs []Pair) Settings {
	return rebuild(s, push_pairs(s.defaults, pairs), s.entries, s.overrides, s.loaded)
}

// set 写入最高优先级层（命令行 flag 就落在这里）。
pub fn (s Settings) set(key string, value string) Settings {
	return rebuild(s, s.defaults, s.entries, push_pair(s.overrides, Pair{
		key:   key
		value: value
	}), s.loaded)
}

// --- 读取 --------------------------------------------------------------------

// str 按 overrides > 环境变量 > entries > defaults 取第一个命中；未命中返回 ''。
pub fn (s Settings) str(key string) string {
	v1, ok1 := last_value(s.overrides, key)
	if ok1 {
		return v1
	}
	if s.prefix != '' {
		e := s.getenv(env_var(s, key))
		if e != '' {
			return e
		}
	}
	v2, ok2 := last_value(s.entries, key)
	if ok2 {
		return v2
	}
	v3, ok3 := last_value(s.defaults, key)
	if ok3 {
		return v3
	}
	return ''
}

// origin 说明这个值来自哪一层：override / env / file / default / missing。
// 排查「为什么线上端口是 3000」时先看它。
pub fn (s Settings) origin(key string) string {
	_, ok1 := last_value(s.overrides, key)
	if ok1 {
		return 'override'
	}
	if s.prefix != '' {
		e := s.getenv(env_var(s, key))
		if e != '' {
			return 'env'
		}
	}
	_, ok2 := last_value(s.entries, key)
	if ok2 {
		return 'file'
	}
	_, ok3 := last_value(s.defaults, key)
	if ok3 {
		return 'default'
	}
	return 'missing'
}

pub fn (s Settings) has(key string) bool {
	return s.origin(key) != 'missing'
}

// int_of 解析整数，空值或格式错误时用 fallback。
pub fn (s Settings) int_of(key string, fallback int) int {
	n, ok := parse_int(s.str(key))
	if !ok {
		return fallback
	}
	return n
}

// bool_of 认 1/true/yes/on 与 0/false/no/off（大小写不限），其余用 fallback。
pub fn (s Settings) bool_of(key string, fallback bool) bool {
	v, ok := parse_bool(s.str(key))
	if !ok {
		return fallback
	}
	return v
}

// keys 列出快照里出现过的键（defaults + entries + overrides，去重保序）。
// 只存在于环境变量里的键无法枚举，需要显式给 `missing`/`require` 传键名。
pub fn (s Settings) keys() []string {
	mut out := []string{}
	out = add_keys(out, s.defaults)
	out = add_keys(out, s.entries)
	out = add_keys(out, s.overrides)
	return out
}

pub fn (s Settings) missing(keys []string) []string {
	mut out := []string{}
	mut i := 0
	for i < keys.len {
		if !s.has(keys[i]) {
			out << keys[i]
		}
		i++
	}
	return out
}

// require 检查必需键，返回 '' 或一条带环境名的错误文案。
pub fn (s Settings) require(keys []string) string {
	miss := s.missing(keys)
	if miss.len == 0 {
		return ''
	}
	return fill(fill(msg_missing_keys, 'env', s.env), 'keys', strings.join(miss, ', '))
}

// validate 做启动前的粗校验：环境名是否在约定档位内，prod 下是否给了密钥。
pub fn (s Settings) validate(secret_keys []string) string {
	if !env_known(s.env) {
		return fill(fill(msg_env_unknown, 'env', s.env), 'known', strings.join(environments(), ', '))
	}
	if s.env == 'prod' {
		mut i := 0
		for i < secret_keys.len {
			k := secret_keys[i]
			v := s.str(k)
			if v == '' {
				return fill(fill(msg_prod_no_secret, 'env', s.env), 'key', k)
			}
			if !secret_ok(v) {
				return fill(fill(msg_secret_short, 'key', k), 'len', '$v.len')
			}
			i++
		}
	}
	return ''
}

// --- 内部 --------------------------------------------------------------------

// rebuild 是唯一安全的「复制」：结构体字面量会分配新对象，直接改 `mut out := s`
// 的字段改的是原件（本子集结构体是堆对象 Value）。
fn rebuild(s Settings, defaults []Pair, entries []Pair, overrides []Pair, loaded []string) Settings {
	return Settings{
		app:       s.app
		env:       s.env
		prefix:    s.prefix
		getenv:    s.getenv
		defaults:  defaults
		entries:   entries
		overrides: overrides
		loaded:    loaded
	}
}

fn last_value(pairs []Pair, key string) (string, bool) {
	mut i := pairs.len - 1
	for i >= 0 {
		if pairs[i].key == key {
			return pairs[i].value, true
		}
		i = i - 1
	}
	return '', false
}

fn push_pair(src []Pair, p Pair) []Pair {
	mut out := []Pair{}
	mut i := 0
	for i < src.len {
		out << src[i]
		i++
	}
	out << p
	return out
}

fn push_pairs(src []Pair, extra []Pair) []Pair {
	mut out := []Pair{}
	mut i := 0
	for i < src.len {
		out << src[i]
		i++
	}
	mut j := 0
	for j < extra.len {
		out << extra[j]
		j++
	}
	return out
}

fn push_text(src []string, text string) []string {
	mut out := []string{}
	mut i := 0
	for i < src.len {
		out << src[i]
		i++
	}
	out << text
	return out
}

fn add_keys(seen []string, pairs []Pair) []string {
	mut out := []string{}
	mut i := 0
	for i < seen.len {
		out << seen[i]
		i++
	}
	mut j := 0
	for j < pairs.len {
		if !has_text(out, pairs[j].key) {
			out << pairs[j].key
		}
		j++
	}
	return out
}

// has_text 判断列表里有没有这个字符串（精确匹配）。
pub fn has_text(list []string, needle string) bool {
	mut i := 0
	for i < list.len {
		if list[i] == needle {
			return true
		}
		i++
	}
	return false
}
