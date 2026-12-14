module os

fn C.getenv(name string) string
fn C.exit(code int) void
fn C.v_ffi_read_file(path string) string
fn C.v_ffi_write_file(path string, text string) int
fn C.v_ffi_exists(path string) int
fn C.v_ffi_is_dir(path string) int
fn C.v_ffi_mkdir(path string) int
fn C.v_ffi_rmdir(path string) int
fn C.v_ffi_rm(path string) int
fn C.v_ffi_rename(from string, to string) int
fn C.v_ffi_getwd() string
fn C.v_ffi_ls(path string) string
fn C.v_ffi_copy_file(from string, to string) int
fn C.v_ffi_file_sha256(path string) string
fn C.v_ffi_file_size(path string) int
fn C.v_exe_path() string
fn C.system(cmd string) int

pub fn args() []string {
	mut result := []string{}
	for i := 0; i < argc(); i++ {
		result << arg(i)
	}
	return result
}

pub fn getenv(key string) string {
	return C.getenv(key)
}

pub fn exit(code int) {
	C.exit(code)
}

// executable 返回当前进程可执行文件的路径；自举驱动靠它从 `bin/vlang`
// 反推仓库根，不依赖调用者的 cwd。
pub fn executable() string {
	return C.v_exe_path()
}

// system 跑一条 shell 命令行并返回退出码（0 表示成功）。子集里没有进程
// API，自举驱动调 C 编译器就走这里；命令串由调用方负责加引号。
pub fn system(cmd string) int {
	return C.system(cmd)
}

pub fn temp_dir() string {
	tmp := getenv('TMPDIR')
	if tmp != '' {
		return tmp
	}
	temp := getenv('TEMP')
	if temp != '' {
		return temp
	}
	return '/tmp'
}

pub fn read_file(path string) string {
	return C.v_ffi_read_file(path)
}

pub fn write_file(path string, text string) {
	C.v_ffi_write_file(path, text)
}

pub fn exists(path string) bool {
	return C.v_ffi_exists(path) != 0
}

pub fn is_dir(path string) bool {
	return C.v_ffi_is_dir(path) != 0
}

pub fn is_file(path string) bool {
	if !exists(path) {
		return false
	}
	return !is_dir(path)
}

pub fn getwd() string {
	return C.v_ffi_getwd()
}

// mkdir creates one directory level; it reports success when the directory
// already exists, so callers can retry without branching.
pub fn mkdir(path string) bool {
	if exists(path) {
		return is_dir(path)
	}
	return C.v_ffi_mkdir(path) != 0
}

pub fn mkdir_all(path string) bool {
	if path == '' {
		return false
	}
	if is_dir(path) {
		return true
	}
	parent := dir(path)
	if parent != path && parent != '.' && parent != '/' {
		if !is_dir(parent) {
			mkdir_all(parent)
		}
	}
	if exists(path) {
		return is_dir(path)
	}
	return mkdir(path)
}

pub fn rmdir(path string) bool {
	return C.v_ffi_rmdir(path) != 0
}

pub fn rm(path string) bool {
	return C.v_ffi_rm(path) != 0
}

pub fn rename(old_path string, new_path string) bool {
	return C.v_ffi_rename(old_path, new_path) != 0
}

// copy_file 逐字节复制文件（可执行文件也能搬），成功返回 true。
pub fn copy_file(from string, to string) bool {
	return C.v_ffi_copy_file(from, to) == 0
}

// file_hash 返回文件内容的 SHA-256 小写十六进制摘要，读不到文件给空串。
// 二进制安全，构建缓存用它给源码与产物做指纹。
pub fn file_hash(path string) string {
	return C.v_ffi_file_sha256(path)
}

// file_size 返回文件字节数，读不到给 -1。
pub fn file_size(path string) int {
	return C.v_ffi_file_size(path)
}

// ls returns the sorted entry names of a directory, without `.` and `..`.
// Sorting keeps compiler output deterministic across filesystems.
pub fn ls(path string) []string {
	raw := C.v_ffi_ls(path)
	if raw == '' {
		return []string{}
	}
	mut names := raw.split('\n')
	names.sort()
	return names
}

// join_path normalises separators to `/`, which every supported C runtime
// accepts on input; comparisons between joined paths then stay predictable.
pub fn join_path(a string, b string) string {
	left := a.replace('\\', '/')
	right := b.replace('\\', '/')
	if left == '' {
		return right
	}
	if right == '' {
		return left
	}
	if left.ends_with('/') {
		return left + right
	}
	return left + '/' + right
}

pub fn dir(path string) string {
	p := path.replace('\\', '/')
	parts := p.split('/')
	if parts.len < 2 {
		return '.'
	}
	mut out := ''
	for i := 0; i < parts.len - 1; i++ {
		if i == 0 {
			out = parts[0]
		} else {
			out = out + '/' + parts[i]
		}
	}
	if out == '' {
		return '/'
	}
	return out
}

pub fn base(path string) string {
	p := path.replace('\\', '/')
	parts := p.split('/')
	for i := parts.len - 1; i >= 0; i-- {
		if parts[i] != '' {
			return parts[i]
		}
	}
	return p
}

pub fn ext(path string) string {
	name := base(path)
	parts := name.split('.')
	if parts.len < 2 {
		return ''
	}
	return '.' + parts[parts.len - 1]
}