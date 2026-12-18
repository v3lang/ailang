import config
import os

// 四层优先级的钉子：override > env > file > default。
// 环境变量用 fake 读取器注入，用例不依赖测试进程的真实环境；
// 测试运行时 cwd 是本次用例的临时目录，所以 .env 直接写在当前目录。

fn fake_env(key string) string {
	if key == 'DEMO_PORT' {
		return '9000'
	}
	if key == 'DEMO_MODE' {
		return 'from-env'
	}
	return ''
}

fn empty_env(key string) string {
	return ''
}

fn main() {
	file := 'cfg_demo.env'
	os.write_file(file, 'port=7000\nhost=10.0.0.9\n')

	base := config.new_settings_with('demo', 'dev', '', fake_env)
	en := base.env
	px := base.prefix
	println('env_name=$en prefix=$px')

	s := base.with_default('port', '8080')
	d1 := s.str('port')
	d2 := s.origin('port')
	println('default port=$d1 origin=$d2')

	e1 := s.str('port')
	e2 := s.origin('port')
	println('env port=$e1 origin=$e2')

	// 文件层：host 只有文件值；port 在文件里是 7000，但环境变量 9000 仍然赢
	layer := base.with_default('host', '127.0.0.1')
	from_file, err := config.load_file(layer, file)
	if err != '' {
		println('load_file failed')
		return
	}
	fh := from_file.str('host')
	fo := from_file.origin('host')
	println('file host=$fh origin=$fo')
	fp := from_file.str('port')
	fpo := from_file.origin('port')
	println('file port=$fp origin=$fpo')

	// set 压过环境变量：命令行最高
	cli := from_file.set('port', '3000')
	c1 := cli.str('port')
	c2 := cli.origin('port')
	c3 := from_file.str('port')
	println('cli port=$c1 origin=$c2 untouched=$c3')

	// 快照互不干扰
	bk := base.keys()
	fk := from_file.keys()
	ck := cli.keys()
	println('snapshot keys base=${bk.len} file=${fk.len} cli=${ck.len}')

	// 类型解析与兜底
	i1 := cli.int_of('port', 1)
	i2 := cli.int_of('nope', 7)
	i3 := cli.int_of('host', 55)
	println('int=$i1 fallback=$i2 bad=$i3')
	bo1 := cli.bool_of('debug', false)
	bo2 := cli.bool_of('quiet', true)
	bo3 := cli.bool_of('missing_switch', true)
	println('bool debug=$bo1 quiet=$bo2 missing=$bo3')

	// 必需键
	miss := cli.missing(['port', 'db.path', 'session_secret'])
	m0 := miss[0]
	m1 := miss[1]
	println('missing=${miss.len} $m0/$m1')
	req1 := cli.require(['port'])
	println('require_ok=[$req1]')
	req2 := cli.require(['session_secret'])
	println('require_err=[$req2]')

	// 键 -> 环境变量名：点与横线都变下划线
	ev1 := config.env_var(cli, 'db.host')
	ev2 := config.env_var(cli, 'log-level')
	println('envvar=$ev1 $ev2')

	// has / origin 对得上
	h1 := cli.has('port')
	h2 := cli.has('nope')
	h3 := cli.origin('nope')
	println('has port=$h1 nope=$h2 origin=$h3')

	// keys 去重保序
	mut seen := ''
	mut i := 0
	for i < ck.len {
		seen = seen + ck[i] + ' '
		i++
	}
	println('keys=$seen')

	// 没有环境源时退回默认值
	plain := config.new_settings_with('demo', 'test', '', empty_env)
	plain2 := plain.with_default('port', '8080')
	p1 := plain2.str('port')
	p2 := plain2.origin('port')
	println('plain port=$p1 origin=$p2')

	// validate：未知环境名、prod 缺密钥、prod 密钥过短、prod 正常
	unknown := config.new_settings_with('demo', 'staging', '', empty_env)
	u := unknown.validate([]string{})
	println('unknown=[$u]')
	prod := config.new_settings_with('demo', 'prod', '', empty_env)
	pv1 := prod.validate(['session_secret'])
	println('prod_nosecret=[$pv1]')
	prod2 := prod.set('session_secret', 'short')
	pv2 := prod2.validate(['session_secret'])
	println('prod_short=[$pv2]')
	prod3 := prod.set('session_secret', '0123456789abcdef0123456789abcdef')
	pv3 := prod3.validate(['session_secret'])
	println('prod_ok=[$pv3]')

	// summary：敏感键脱敏，其余照实
	sum := config.new_settings_with('demo', 'dev', '', empty_env)
	sum2 := sum.with_default('port', '8080')
	sum3 := sum2.with_default('session_secret', '0123456789abcdef')
	sum4 := sum3.with_default('db.password', 'hunter2')
	println(sum4.summary())

	os.rm(file)
	println('done')
}
