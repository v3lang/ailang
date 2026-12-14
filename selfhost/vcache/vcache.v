// selfhost/vcache -- 自举编译器的内容寻址构建缓存。
//
// 口径对齐 `vlib/compiler/vcache.py`，但只缓存可执行文件（`-c` 生成的 C 还会被
// C 编译器吃掉大部分时间成本里最小的一段，缓存 C 没意义）。key 是
// `SHA-256(schema|kind|version|编译器指纹|源绝对路径|原样路径|flags)` 再混入源文
// 件正文；条目里额外记下本次真正读过的依赖文件和它们的目录摘要，命中前逐项复核。
//
// 命中判据（缺一即未命中，重新编译）：
//   1. `meta.txt` 存在且 schema/key/kind 都匹配；
//   2. 产物文件在，且摘要是记录里的那个；
//   3. 每个依赖文件在，且摘要一致；
//   4. 每个依赖目录的 `*.v` 集合摘要一致（覆盖“模块目录里加删文件”）。
//
// 环境变量：`VLANG_CACHE_DIR` 换根目录，`VLANG_NO_CACHE=1` 整体关闭。
module vcache

import os
import strings
import crypto.sha256

const off_var = 'VLANG_NO_CACHE'
const dir_var = 'VLANG_CACHE_DIR'

// Spec 是拼 key 需要的全部输入；src 是命令行原样的拼写，src_abs 是绝对路径。
pub struct Spec {
pub mut:
	kind     string
	version  string
	compiler string
	src      string
	src_abs  string
	cwd      string
	flags    string
}

fn env_on(name string) bool {
	v := os.getenv(name).trim_space()
	return v == '1' || v == 'true' || v == 'yes' || v == 'on'
}

// enabled 报告缓存是否被环境变量关掉。
pub fn enabled() bool {
	return !env_on(off_var)
}

// cache_root 定缓存根：命令行 > 环境变量 > 仓库内 `.cache/build`。
pub fn cache_root(repo_root string, override string) string {
	want := override.trim_space()
	if want != '' {
		return want
	}
	from_env := os.getenv(dir_var).trim_space()
	if from_env != '' {
		return from_env
	}
	return os.join_path(repo_root, dir_fallback)
}

// abs_path 把相对路径补成绝对路径；子集里没有 `abspath`，这里只处理常见形态。
pub fn abs_path(p string) string {
	if p == '' {
		return p
	}
	if p.starts_with('/') {
		return p
	}
	if p.len > 1 && p.index(':') == 1 {
		return p
	}
	if p.starts_with('./') || p.starts_with('.\\') {
		return os.join_path(os.getwd(), p[2..p.len])
	}
	return os.join_path(os.getwd(), p)
}

// file_digest 给文件内容做指纹；不存在给空串。
pub fn file_digest(path string) string {
	if !os.is_file(path) {
		return ''
	}
	return os.file_hash(path)
}

// dir_digest 只覆盖目录顶层的 `*.v` 名字集合与各自内容：模块目录加删文件、
// 改内容都会变，子目录另算（每个依赖文件所在的目录都会单独记一条）。
pub fn dir_digest(dir string) string {
	if !os.is_dir(dir) {
		return 'missing'
	}
	mut names := []string{}
	for name in os.ls(dir) {
		if name.ends_with('.v') && os.is_file(os.join_path(dir, name)) {
			names << name
		}
	}
	names.sort()
	mut rec := ''
	for name in names {
		rec = rec + name + '\n' + file_digest(os.join_path(dir, name)) + '\n'
	}
	return sha256.hexhash(rec)
}

fn walk_v(dir string, keep_all bool) []string {
	mut out := []string{}
	if !os.is_dir(dir) {
		return out
	}
	for name in os.ls(dir) {
		p := os.join_path(dir, name)
		if os.is_dir(p) {
			for f in walk_v(p, keep_all) {
				out << f
			}
		} else if keep_all || name.ends_with('.v') {
			out << p
		}
	}
	return out
}

// compiler_digest 是整个编译器的指纹：`selfhost/**/*.v` 加 `vlib/compiler/crt`
// 全部文件。改了任何一处（含运行时），所有缓存条目自动失效。
pub fn compiler_digest(repo_root string) string {
	mut files := walk_v(os.join_path(repo_root, 'selfhost'), false)
	for f in walk_v(os.join_path(repo_root, 'vlib/compiler/crt'), true) {
		files << f
	}
	files.sort()
	mut rec := ''
	for f in files {
		rec = rec + f + '\n' + file_digest(f) + '\n'
	}
	return sha256.hexhash(rec)
}

// build_key 算出缓存键。deps 不进 key：依赖变了靠 meta 里的复核发现，
// 这样同一个键在依赖不变时一直可复用。
pub fn build_key(sp Spec) string {
	mut rec := 'schema=' + schema + '\n'
	rec = rec + 'kind=' + sp.kind + '\n'
	rec = rec + 'version=' + sp.version + '\n'
	rec = rec + 'compiler=' + sp.compiler + '\n'
	rec = rec + 'src=' + sp.src_abs + '\n'
	rec = rec + 'arg=' + sp.src + '\n'
	rec = rec + 'cwd=' + sp.cwd + '\n'
	rec = rec + 'flags=' + sp.flags + '\n'
	rec = rec + 'body=' + file_digest(sp.src_abs) + '\n'
	return sha256.hexhash(rec)
}

// entry_dir 是 `<root>/<kind>/<key 前两位>/<key>`：分两级散列，避免单目录堆几万项。
pub fn entry_dir(root string, kind string, key string) string {
	if key.len < 2 {
		return os.join_path(os.join_path(root, kind), key)
	}
	return os.join_path(os.join_path(os.join_path(root, kind), key[0..2]), key)
}

fn dep_dirs(deps []string) []string {
	mut dirs := []string{}
	for d in deps {
		p := os.dir(d)
		mut seen := false
		for x in dirs {
			if x == p {
				seen = true
			}
		}
		if !seen {
			dirs << p
		}
	}
	return dirs
}

// store 把产物写进条目目录；先写进 `.stage-<key>` 再整体改名，meta 最后落盘，
// 半成品不会让后来的进程误判命中。返回 true 表示这次真的存进去了。
pub fn store(root string, kind string, key string, artifact string, deps []string) bool {
	parent := os.join_path(root, kind)
	if !os.mkdir_all(parent) {
		return false
	}
	entry := entry_dir(root, kind, key)
	if os.is_dir(entry) {
		return false
	}
	stage := os.join_path(parent, '.stage-' + key)
	if os.is_dir(stage) {
		clear_dir(stage)
		os.rmdir(stage)
	}
	if !os.mkdir_all(stage) {
		return false
	}
	if !os.copy_file(artifact, os.join_path(stage, artifact_name)) {
		return false
	}
	mut lines := []string{}
	lines << 'schema ' + schema
	lines << 'kind ' + kind
	lines << 'key ' + key
	lines << 'artifact ' + artifact_name
	lines << 'artifact_sha ' + file_digest(os.join_path(stage, artifact_name))
	for d in deps {
		lines << 'dep ' + d + '|' + file_digest(d)
	}
	for d in dep_dirs(deps) {
		lines << 'dir ' + d + '|' + dir_digest(d)
	}
	os.write_file(os.join_path(stage, meta_name), strings.join(lines, '\n') + '\n')
	// 条目按 `<kind>/<key 前两位>/<key>` 分两级，父目录要先建出来，否则改名失败。
	if !os.mkdir_all(os.dir(entry)) {
		clear_dir(stage)
		os.rmdir(stage)
		return false
	}
	if !os.rename(stage, entry) {
		clear_dir(stage)
		os.rmdir(stage)
		return false
	}
	return true
}

// lookup 复核条目是否可用，可用时返回条目目录，否则返回空串。
pub fn lookup(root string, kind string, key string) string {
	entry := entry_dir(root, kind, key)
	meta := os.read_file(os.join_path(entry, meta_name))
	if meta == '' {
		return ''
	}
	mut art := ''
	mut art_sha := ''
	for raw in meta.split('\n') {
		line := raw.trim_space()
		if line == '' {
			continue
		}
		sp := line.index(' ')
		if sp < 0 {
			continue
		}
		kind_word := line[0..sp]
		rest := line[sp + 1..line.len]
		if kind_word == 'schema' {
			if rest != schema {
				return ''
			}
		} else if kind_word == 'kind' {
			if rest != kind {
				return ''
			}
		} else if kind_word == 'key' {
			if rest != key {
				return ''
			}
		} else if kind_word == 'artifact' {
			art = rest
		} else if kind_word == 'artifact_sha' {
			art_sha = rest
		} else if kind_word == 'dep' {
			bar := rest.index('|')
			if bar < 0 {
				return ''
			}
			path := rest[0..bar]
			want := rest[bar + 1..]
			if file_digest(path) != want {
				return ''
			}
		} else if kind_word == 'dir' {
			bar := rest.index('|')
			if bar < 0 {
				return ''
			}
			path := rest[0..bar]
			want := rest[bar + 1..]
			if dir_digest(path) != want {
				return ''
			}
		}
	}
	if art == '' {
		return ''
	}
	got := file_digest(os.join_path(entry, art))
	if got == '' || got != art_sha {
		return ''
	}
	return entry
}

// restore 把命中条目的产物搬回目标路径，并按平台补可执行权限。
pub fn restore(entry string, out string) bool {
	if !os.copy_file(os.join_path(entry, artifact_name), out) {
		return false
	}
	if !os.executable().ends_with('.exe') {
		os.system('chmod +x "' + out + '" 2>/dev/null')
	}
	return true
}

fn count_files(dir string) (int, int) {
	mut n := 0
	mut bytes := 0
	for name in os.ls(dir) {
		p := os.join_path(dir, name)
		if os.is_dir(p) {
			c, b := count_files(p)
			n = n + c
			bytes = bytes + b
		} else if os.is_file(p) {
			sz := os.file_size(p)
			if sz > 0 {
				bytes = bytes + sz
			}
			n = n + 1
		}
	}
	return n, bytes
}

fn count_entries(root string, kind string) int {
	mut n := 0
	if !os.is_dir(os.join_path(root, kind)) {
		return n
	}
	for first in os.ls(os.join_path(root, kind)) {
		mid := os.join_path(os.join_path(root, kind), first)
		if !os.is_dir(mid) || first.starts_with('.') {
			continue
		}
		for key in os.ls(mid) {
			if os.is_dir(os.join_path(mid, key)) {
				n = n + 1
			}
		}
	}
	return n
}

// stats 返回缓存条目数与占用字节数，供 `--cache-stats` 打印。
pub fn stats(root string) (int, int) {
	n := count_entries(root, kind_exe)
	mut bytes := 0
	if os.is_dir(root) {
		_, bytes = count_files(root)
	}
	return n, bytes
}

// clear_dir 递归删目录内容（子集里 `rmdir` 不递归）。
fn clear_dir(dir string) bool {
	for name in os.ls(dir) {
		p := os.join_path(dir, name)
		if os.is_dir(p) {
			clear_dir(p)
			os.rmdir(p)
		} else {
			os.rm(p)
		}
	}
	return true
}

// clear 清空整个缓存根，返回删掉的条目数与释放字节数。
pub fn clear(root string) (int, int) {
	n := count_entries(root, kind_exe)
	mut bytes := 0
	if os.is_dir(root) {
		_, bytes = count_files(root)
	}
	for kind in os.ls(root) {
		p := os.join_path(root, kind)
		if os.is_dir(p) {
			clear_dir(p)
			os.rmdir(p)
		}
	}
	return n, bytes
}
