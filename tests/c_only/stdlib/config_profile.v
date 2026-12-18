import config
import os
import strings

// 分环境加载：`<dir>/<app>.env` 打底，`<dir>/<app>.<env>.env` 覆盖。
// 测试 cwd 是临时目录，配置文件就地建，跑完删。

fn empty_env(key string) string {
	return ''
}

fn main() {
	dir := 'cfgdir'
	os.mkdir(dir)
	os.write_file('cfgdir/contacts.env', 'port=8080\nmode=shared\n')
	os.write_file('cfgdir/contacts.dev.env', 'port=9090\ndebug=true\n')
	os.write_file('cfgdir/contacts.prod.env', 'host=0.0.0.0\nmode=prod\n')

	base := config.new_settings_with('contacts', 'dev', '', empty_env)
	dev, derr := config.load_profile(base, dir)
	if derr != '' {
		println('dev load failed')
		return
	}
	dp := dev.str('port')
	dm := dev.str('mode')
	dd := dev.str('debug')
	println('dev port=$dp mode=$dm debug=$dd')
	po := dev.origin('port')
	println('dev origin port=$po loaded=${dev.loaded.len}')

	prod := config.new_settings_with('contacts', 'prod', '', empty_env)
	pd, perr := config.load_profile(prod, dir)
	if perr != '' {
		println('prod load failed')
		return
	}
	pp := pd.str('port')
	ph := pd.str('host')
	pm := pd.str('mode')
	println('prod port=$pp host=$ph mode=$pm')
	loaded_list := pd.loaded
	println('prod files=${loaded_list[0]} ${loaded_list[1]}')

	// 没有环境覆盖文件时只有底稿，缺文件不算错
	test := config.new_settings_with('contacts', 'test', '', empty_env)
	td, terr := config.load_profile(test, dir)
	tp := td.str('port')
	println('test port=$tp err=[$terr] loaded=${td.loaded.len}')

	// 显式 load_file：文件不存在要报错
	missing := 'cfgdir/nope.env'
	_, merr := config.load_file(base, missing)
	has_not_found := strings.contains(merr, 'not found')
	println('missing err=$has_not_found')

	// load_file_if_exists：有就加载，没有不报错
	opt, oerr := config.load_file_if_exists(base, missing)
	println('optional err=[$oerr] loaded=${opt.loaded.len}')

	// 语法错误：首错带行号
	os.write_file('cfgdir/broken.env', 'a=1\nbroken line\n')
	_, berr := config.load_file(base, 'cfgdir/broken.env')
	has_line2 := strings.contains(berr, 'line 2')
	println('broken err=$has_line2 [$berr]')

	// 配置目录写错必须报错（不能静默退回默认值）
	_, nodir_err := config.load_profile(base, 'cfgdir_missing_dir')
	nodir := strings.contains(nodir_err, 'config directory not found')
	println('nodir err=$nodir')
	os.mkdir('cfgdir_empty')
	_, nobase_err := config.load_profile(base, 'cfgdir_empty')
	nobase := strings.contains(nobase_err, 'contacts.env')
	println('nobase err=$nobase')
	os.rmdir('cfgdir_empty')

	// 路径拼接：目录带不带分隔符都行
	p1 := config.profile_base('cfgdir', 'contacts')
	p2 := config.profile_env('cfgdir', 'contacts', 'prod')
	p3 := config.profile_base('cfgdir/', 'contacts')
	p4 := config.profile_base('', 'contacts')
	println('paths=$p1 $p2')
	println('paths slash=$p3 bare=$p4')
	println('env name default=${config.env_name('')} upper=${config.env_name(' PROD ')}')
	println('known dev=${config.env_known('dev')} staging=${config.env_known('staging')}')

	os.rm('cfgdir/contacts.env')
	os.rm('cfgdir/contacts.dev.env')
	os.rm('cfgdir/contacts.prod.env')
	os.rm('cfgdir/broken.env')
	os.rmdir(dir)
}
