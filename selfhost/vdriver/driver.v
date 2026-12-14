// selfhost/vdriver/driver.v -- 自举编译器的命令行层。
//
// 目标是把 `bin/vlang src.v` 变成一条命令出可执行文件：解析参数、找到运行时
// 源码（`vlib/compiler/crt`）、把裁剪后的 `funcs.c`/`messages.h` 写到生成的 C
// 旁边、调 C 编译器、按 `-k` 决定留不留中间文件。C 代码生成本身仍在
// `selfhost/codegen.v`，本模块不 import 它，避免循环依赖。
module vdriver

import os
import strings

// Opts 是从命令行解出来的意图；错误通过返回值第二项给出（空串表示成功）。
pub struct Opts {
pub mut:
	src         string
	out         string
	emit_c      bool
	keep_c      bool
	cc          string
	cc_opt      string
	release     bool
	cc_set      bool
	opt         bool
	no_cache    bool
	cache_dir   string
	cache_stats bool
	cache_clear bool
	help        bool
	version     bool
}

pub fn parse_args(args []string) (Opts, string) {
	mut o := Opts{
		cc: 'tcc'
	}
	mut i := 1
	for i < args.len {
		a := args[i]
		if a == '-h' || a == '--help' {
			o.help = true
		} else if a == '-v' || a == '--version' {
			o.version = true
		} else if a == '-c' || a == '--emit-c' {
			o.emit_c = true
		} else if a == '-k' || a == '--keep-c' {
			o.keep_c = true
		} else if a == '-O' || a == '--opt' {
			o.opt = true
		} else if a == '--no-cache' {
			o.no_cache = true
		} else if a == '--cache-stats' {
			o.cache_stats = true
		} else if a == '--cache-clear' {
			o.cache_clear = true
		} else if a == '--cache-dir' {
			i = i + 1
			if i >= args.len {
				return o, fill(msg_missing_value, 'flag', a)
			}
			o.cache_dir = args[i]
		} else if a == '-o' || a == '--out' {
			i = i + 1
			if i >= args.len {
				return o, fill(msg_missing_value, 'flag', a)
			}
			o.out = args[i]
		} else if a == '--cc' {
			i = i + 1
			if i >= args.len {
				return o, fill(msg_missing_value, 'flag', a)
			}
			o.cc = args[i]
			o.cc_set = true
		} else if a == '--cc-opt' {
			i = i + 1
			if i >= args.len {
				return o, fill(msg_missing_value, 'flag', a)
			}
			bad := check_cc_opt(args[i])
			if bad != '' {
				return o, bad
			}
			o.cc_opt = args[i]
		} else if a == '--release' {
			o.release = true
		} else if a.starts_with('-') {
			return o, fill(msg_unknown_flag, 'flag', a)
		} else {
			if o.src != '' {
				return o, fill(msg_extra_arg, 'arg', a)
			}
			o.src = a
		}
		i = i + 1
	}
	if o.src == '' && !o.help && !o.version && !o.cache_stats && !o.cache_clear {
		return o, msg_need_src
	}
	return o, ''
}

// usage_text 拼出帮助文本：一行用法加逐项说明，换行在这里统一加。
pub fn usage_text() string {
	mut lines := []string{}
	lines << usage
	lines << usage_o
	lines << usage_c
	lines << usage_k
	lines << usage_O
	lines << usage_cache
	lines << usage_no_cache
	lines << usage_cache_dir
	lines << usage_cache_stats
	lines << usage_cache_clear
	lines << usage_cc
	lines << usage_cc_opt
	lines << usage_release
	lines << usage_v
	lines << usage_h
	return strings.join(lines, '\n')
}

fn strip_ext(path string) string {
	base := os.base(path)
	ext := os.ext(base)
	if ext == '' {
		return path
	}
	return path[0..path.len - ext.len]
}

fn stem(path string) string {
	base := os.base(path)
	ext := os.ext(base)
	if ext == '' {
		return base
	}
	return base[0..base.len - ext.len]
}

fn parent_dir(path string) string {
	dir := os.dir(path)
	if dir == '' {
		return '.'
	}
	return dir
}

// default_out 推出默认产物：`-c` 给同名 `.c`，否则给可执行文件（Windows 带 .exe）。
pub fn default_out(src string, emit_c bool, exe_suffix bool) string {
	stem_path := strip_ext(src)
	if emit_c {
		return stem_path + '.c'
	}
	if exe_suffix {
		return stem_path + '.exe'
	}
	return stem_path
}

// c_path_of 是中间 C 的落点：可执行文件同名换 `.c`，与源文件同目录。
pub fn c_path_of(out string) string {
	return strip_ext(out) + '.c'
}

// looks_windows 用可执行后缀判断平台：子集里没有编译期平台分支，但
// `os.executable()` 在 Windows 上一定以 `.exe` 结尾。
pub fn looks_windows() bool {
	return os.executable().ends_with('.exe')
}

// find_repo_root 从可执行文件所在目录向上找含运行时源码的仓库根；
// 找不到再看 cwd（测试里的 stage1 二进制落在临时目录）。
pub fn find_repo_root() string {
	probe := 'vlib/compiler/crt/funcs.c'
	mut dir := parent_dir(os.executable())
	mut guard := 0
	for guard < 64 {
		if os.exists(os.join_path(dir, probe)) {
			return dir
		}
		up := parent_dir(dir)
		// 走到盘符根时 `os.dir` 会退成 "."，那时改从 cwd 再试，别把相对路径当仓库根。
		if up == dir || up == '.' {
			break
		}
		dir = up
		guard = guard + 1
	}
	dir = os.getwd()
	guard = 0
	for guard < 64 {
		if os.exists(os.join_path(dir, probe)) {
			return dir
		}
		up := parent_dir(dir)
		if up == dir || up == '.' {
			break
		}
		dir = up
		guard = guard + 1
	}
	return ''
}

// find_cc 按 TCC 环境变量 -> 仓库内 third/tcc -> PATH 上的裸名字 找 TCC；
// 其它编译器名字（gcc/clang/绝对路径）原样交回去，找不到由 C 编译器报错。
pub fn find_cc(root string, want string) string {
	if want != '' && want != 'tcc' {
		return want
	}
	env := os.getenv('TCC')
	if env != '' && os.exists(env) {
		return env
	}
	mut name := 'tcc'
	if looks_windows() {
		name = 'tcc.exe'
	}
	local := os.join_path(root, 'third/tcc/' + name)
	if os.exists(local) {
		return local
	}
	return 'tcc'
}

// quote 在含空格时加引号；其余原样，避免把 cmd 的解析规则带进来。
pub fn quote(path string) string {
	if path.contains(' ') {
		return '"' + path + '"'
	}
	return path
}

// system_cmd 把命令串交给 shell 执行，返回退出码。
pub fn system_cmd(cmd string) int {
	return os.system(cmd)
}

// build_cmd 拼 C 编译器命令行；Unix 下补 -lm（`fn C.sqrt` 之类落在 libm）
// 与 -lpthread（vlib/sync、vlib/thread 在 POSIX 上用 pthread）。
// Windows 下补 -lws2_32，与 `vcc.py` 保持一致：`vlib/net` 走 winsock，
// 不链这个导入库会报 `_WSAStartup@16` 未定义；没有 socket 调用的程序
// 不会留下导入项，因此体积门禁不受影响。
// cc_opt 只能是 check_cc_opt 放行的开关，拼串时不加引号。
pub fn build_cmd(cc string, cc_opt string, c_path string, out string) string {
	mut cmd := quote(cc) + ' -o ' + quote(out)
	if cc_opt != '' {
		cmd = cmd + ' ' + cc_opt
	}
	cmd = cmd + ' ' + quote(c_path)
	if !looks_windows() {
		cmd = cmd + ' -lm -lpthread'
	} else {
		cmd = cmd + ' -lws2_32'
	}
	return cmd
}

// version_of 从 `vlib/compiler/version.py` 里取版本号，保持单一来源。
pub fn version_of(root string) string {
	path := os.join_path(root, 'vlib/compiler/version.py')
	text := os.read_file(path)
	key := 'VERSION = "'
	at := text.index(key)
	if at < 0 {
		return ''
	}
	rest := text[at + key.len..text.len]
	stop := rest.index('"')
	if stop < 0 {
		return ''
	}
	return rest[0..stop]
}