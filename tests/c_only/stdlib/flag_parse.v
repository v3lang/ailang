import flag

fn demo_set() flag.FlagSet {
	mut fs := flag.new_flagset('demo')
	fs.bool_flag('v', false, 'verbose output')
	fs.bool_flag('dry-run', true, 'do not write anything')
	fs.int_flag('port', 8080, 'listen port')
	fs.string_flag('name', 'vlang', 'service name')
	fs.string_flag('empty', '', 'optional text')
	return fs
}

fn main() {
	mut fs := demo_set()
	println(fs.usage_text())

	ok := fs.parse(['-v', '--port=9000', '-name', 'svc', 'a', 'b'])
	println('ok=$ok err=[${fs.error()}]')
	println('v=${fs.get_bool('v')} port=${fs.get_int('port')} name=${fs.get_string('name')}')
	println('set_port=${fs.is_set('port')} set_name=${fs.is_set('name')} set_v=${fs.is_set('v')}')
	println(fs.args())
	println('missing_name=[${fs.get_string('nope')}] missing_int=${fs.get_int('nope')}')

	// 默认值不因解析而被改写
	mut fresh := flag.new_flagset('fresh')
	fresh.bool_flag('v', false, 'v')
	fresh.int_flag('port', 8080, 'port')
	fresh.string_flag('name', 'vlang', 'name')
	println('defaults port=${fresh.get_int('port')} name=${fresh.get_string('name')} v=${fresh.get_bool('v')}')
	println('unset=${fresh.is_set('port')}')

	mut one := flag.new_flagset('one')
	one.bool_flag('dry-run', true, 'dry')
	one.bool_flag('v', false, 'v')
	println('dry_default=${one.get_bool('dry-run')}')
	one.parse(['--dry-run=false'])
	println('dry_after=${one.get_bool('dry-run')} set=${one.is_set('dry-run')}')
	one.parse(['--v=1'])
	println('v_after=${one.get_bool('v')}')
	one.parse(['--v=true'])
	println('v_true=${one.get_bool('v')}')

	// 错误文案：每个用例都用一份干净的 FlagSet
	mut e1 := demo_set()
	println('e1=${e1.parse(['--nope'])} ${e1.error()}')
	mut e2 := demo_set()
	println('e2=${e2.parse(['--port'])} ${e2.error()}')
	mut e3 := demo_set()
	println('e3=${e3.parse(['--port=xx'])} ${e3.error()}')
	mut e4 := demo_set()
	println('e4=${e4.parse(['--v=maybe'])} ${e4.error()}')
	mut e5 := demo_set()
	println('e5=${e5.parse(['-'])} ${e5.error()}')
	mut e6 := demo_set()
	println('e6=${e6.parse(['--'])} ${e6.error()}')
	mut e7 := demo_set()
	println('e7=${e7.parse(['---x'])} ${e7.error()}')

	// `--` 之后的全部进位置参数
	mut tail := flag.new_flagset('tail')
	tail.bool_flag('v', false, 'v')
	println('tail=${tail.parse(['--', '-v', 'x'])} args=${tail.args()} v=${tail.get_bool('v')}')

	// -h/--help 只置标志位
	println('help=${fs.help_requested()}')
	println('help_ok=${fs.parse(['-h'])} help=${fs.help_requested()}')
	println('help_long=${fs.parse(['--help'])} help=${fs.help_requested()}')

	// parse_int / parse_bool：先去掉首尾空白
	p1, ok1 := flag.parse_int(' 12 ')
	println('int1=$p1 $ok1')
	p2, ok2 := flag.parse_int('-45')
	println('int2=$p2 $ok2')
	p3, ok3 := flag.parse_int('12a')
	println('int3=$p3 $ok3')
	p4, ok4 := flag.parse_int('')
	println('int4=$p4 $ok4')
	p5, ok5 := flag.parse_int('99999999999')
	println('int5=$p5 $ok5')
	b1, bok1 := flag.parse_bool('TRUE')
	println('bool1=$b1 $bok1')
	b2, bok2 := flag.parse_bool(' 0 ')
	println('bool2=$b2 $bok2')
	b3, bok3 := flag.parse_bool('yes')
	println('bool3=$b3 $bok3')
}
