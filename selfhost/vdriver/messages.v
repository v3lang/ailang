// 自举驱动（`codegen.v` 的 main）用到的全部命令行文本。
// 代码里只引用常量，不内联字符串，与 `vlib/compiler/messages.inc` 的口径一致。
module vdriver

pub const usage = 'usage: vlang <file.v> [-o out] [-c] [-k] [-O] [--release] [--cc-opt flag] [--no-cache] [--cache-dir dir] [--cc tcc|gcc|<path>] [-v] [-h]'
pub const usage_o = '  -o <path>   输出路径；默认是源文件同目录的同名产物（exe 或 .c）'
pub const usage_c = '  -c          只生成 C，不调用 C 编译器'
pub const usage_k = '  -k          保留中间 C 与 funcs.c/messages.h'
pub const usage_O = '  -O, --opt   打开中端常量折叠（默认关；种子与不动点比对都走默认）'
pub const usage_cache = '  --cache     内容寻址构建缓存默认开；构建产物命中时直接复制'
pub const usage_no_cache = '  --no-cache  本次不读也不写构建缓存'
pub const usage_cache_dir = '  --cache-dir <path>  换缓存根目录（默认 <repo>/.cache/build）'
pub const usage_cache_stats = '  --cache-stats  打印缓存条目数与占用字节数'
pub const usage_cache_clear = '  --cache-clear  清空缓存根目录'
pub const usage_cc = '  --cc <name> C 编译器：tcc（默认）、gcc、clang 或可执行文件路径'
pub const usage_cc_opt = '  --cc-opt <flag>  给 C 编译器追加优化开关：-O0/-O1/-O2/-O3/-Os/-g/-g0'
pub const usage_release = '  --release  未显式给 --cc 时改用 gcc，并加 --cc-opt -O2'
pub const usage_v = '  -v          打印版本'
pub const usage_h = '  -h          打印本帮助'

pub const msg_need_src = 'no input file'
pub const msg_missing_value = 'option {flag} needs a value'
pub const msg_unknown_flag = 'unknown option {flag}'
pub const msg_extra_arg = 'unexpected argument {arg}'
pub const msg_bad_cc_opt = 'unsupported --cc-opt value `{flag}`; use -O0/-O1/-O2/-O3/-Os/-g/-g0'
pub const msg_no_crt = 'cannot locate the runtime: vlib/compiler/crt/funcs.c not found'
pub const msg_no_cc = "C compiler `{cc}` not found; set TCC or pass --cc <path>"
pub const msg_cc_failed = 'C compiler failed with exit code {code}'
pub const msg_read = 'cannot read `{path}`'
pub const msg_write = 'cannot write `{path}`'
pub const msg_written = 'wrote {path}'
pub const msg_built = 'built: {path}'
pub const msg_cached = 'built: {path} (cache)'

// check_cc_opt 只放行已知的优化开关：命令行最后是拼成一条 shell 串交给
// os.system，任何自由文本都可能被当成第二条命令。
pub fn check_cc_opt(flag string) string {
	if flag == '-O0' || flag == '-O1' || flag == '-O2' || flag == '-O3' {
		return ''
	}
	if flag == '-Os' || flag == '-g' || flag == '-g0' {
		return ''
	}
	return fill(msg_bad_cc_opt, 'flag', flag)
}

// fill / fill2 与 vmodules 的占位符替换同形，避免每个调用点自己拼字符串。
pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}