import os

fn clean(base string) {
	if !os.exists(base) {
		return
	}
	deep := os.join_path(base, 'sub/deep')
	if os.is_dir(deep) {
		os.rmdir(deep)
	}
	sub := os.join_path(base, 'sub')
	if os.is_dir(sub) {
		os.rmdir(sub)
	}
	names := os.ls(base)
	for name in names {
		os.rm(os.join_path(base, name))
	}
	os.rmdir(base)
}

fn main() {
	base := os.join_path(os.temp_dir(), 'vlang_os_fs_case')
	clean(base)
	println(os.exists(base))
	println(os.ls(base).len)
	println(os.mkdir_all(base))
	println(os.is_dir(base))
	println(os.is_file(base))

	one := os.join_path(base, 'one.txt')
	two := os.join_path(base, 'two.txt')
	os.write_file(one, 'alpha')
	os.write_file(two, 'beta')
	println(os.is_file(one))
	println(os.read_file(two))

	names := os.ls(base)
	println(names.len)
	for name in names {
		println(name)
	}

	println(os.base(one))
	println(os.ext(one))
	println(os.ext(base))
	println(os.dir(two) == base)
	println(os.base('a\\b\\c.txt'))
	println(os.dir('a\\b\\c.txt'))
	println(os.join_path('x/', 'y'))
	println(os.join_path('x', 'y'))
	println(os.getwd().len > 0)

	println(os.rename(one, os.join_path(base, 'z.txt')))
	println(os.exists(one))
	println(os.ls(base).len)

	nested := os.join_path(base, 'sub/deep')
	println(os.mkdir_all(nested))
	println(os.is_dir(nested))
	println(os.is_dir(os.join_path(base, 'sub')))

	println(os.rm(two))
	println(os.rm(os.join_path(base, 'z.txt')))
	println(os.rmdir(nested))
	println(os.rmdir(os.join_path(base, 'sub')))
	println(os.rmdir(base))
	println(os.exists(base))
}