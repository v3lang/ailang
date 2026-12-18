// 分环境加载：`<dir>/<app>.env` 是所有环境共享的底稿，
// `<dir>/<app>.<env>.env` 只叠在对应环境上（后加载的键覆盖前面的）。
//
// 约定：
//   config/contacts.env          共享（比如数据库路径模板、日志级别）
//   config/contacts.dev.env      dev 覆盖（本地端口、调试开关）
//   config/contacts.prod.env     prod 覆盖（监听 0.0.0.0、压掉调试）
//
// 文件名里的 `<app>` 来自 `Settings.app`，所以示例程序只传一个目录。
module config

import os
import strings

pub fn profile_base(dir string, app string) string {
	return join_path(dir, app + '.env')
}

pub fn profile_env(dir string, app string, env string) string {
	return join_path(dir, app + '.' + env_name(env) + '.env')
}

// load_file 读取一个 `.env` 文件叠进 `entries` 层。文件不存在算错误 ——
// 想要「有就加载、没有就算了」请用 `load_file_if_exists`。
pub fn load_file(s Settings, path string) (Settings, string) {
	if !os.exists(path) {
		return s, fill(msg_file_missing, 'path', path)
	}
	text := os.read_file(path)
	pairs, errs := parse_env_text(text)
	if errs.len > 0 {
		return s, errs[0]
	}
	return rebuild(s, s.defaults, push_pairs(s.entries, pairs), s.overrides, push_text(s.loaded, path)), ''
}

pub fn load_file_if_exists(s Settings, path string) (Settings, string) {
	if !os.exists(path) {
		return s, ''
	}
	next, err := load_file(s, path)
	return next, err
}

// load_profile 先底稿后环境覆盖，任一文件解析失败就整体返回错误快照。
// 目录不存在、或底稿 `<app>.env` 缺失都算错误 —— 配置目录写错时宁可起不来，
// 也不要静默退回默认值跑在错误端口上。
pub fn load_profile(s Settings, dir string) (Settings, string) {
	if dir != '' && !os.is_dir(dir) {
		return s, fill(msg_dir_missing, 'path', dir)
	}
	base := profile_base(dir, s.app)
	if !os.exists(base) {
		return s, fill(msg_file_missing, 'path', base)
	}
	step1, e1 := load_file(s, base)
	if e1 != '' {
		return step1, e1
	}
	over := profile_env(dir, s.app, s.env)
	step2, e2 := load_file_if_exists(step1, over)
	if e2 != '' {
		return step2, e2
	}
	return step2, ''
}

fn join_path(dir string, name string) string {
	d := strings.trim_space(dir)
	if d == '' {
		return name
	}
	last := strings.byte_at(d, d.len - 1)
	if last == 47 || last == 92 {
		return d + name
	}
	return d + '/' + name
}
