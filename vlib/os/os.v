module os

fn C.getenv(name string) string
fn C.exit(code int) void
fn C.v_ffi_read_file(path string) string
fn C.v_ffi_write_file(path string, text string) int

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
