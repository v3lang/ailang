import config
import os
import strings

// .env 解析器的边界：注释、空行、export、引号、行内注释、CRLF、BOM、重复键。
// parse_int / parse_bool 单独钉死，它们是 int_of / bool_of 的地基。

fn empty_env(key string) string {
	return ''
}

fn main() {
	text := '# top comment\r\n\r\nport = 8080\r\nexport db.host = "1.2.3.4"\nname="x y"\nnote=z # trailing\nhash=p#1\nempty=\n'
	pairs, errs := config.parse_env_text(text)
	println('pairs=${pairs.len} errs=${errs.len}')
	mut i := 0
	for i < pairs.len {
		k := pairs[i].key
		v := pairs[i].value
		println('  $k=[$v]')
		i++
	}

	// 重复键：解析层不合并（两条都返回），取值层后者赢
	dup := 'a=1\na=2\n'
	dp, de := config.parse_env_text(dup)
	println('dup pairs=${dp.len} errs=${de.len}')
	file := 'cfg_dup.env'
	os.write_file(file, dup)
	s := config.new_settings_with('demo', 'dev', '', empty_env)
	s2 := s.with_default('a', '0')
	loaded, lerr := config.load_file(s2, file)
	dv := loaded.str('a')
	dor := loaded.origin('a')
	println('dup value=$dv origin=$dor err=[$lerr]')

	// 格式错误：无等号、空键、非法键
	bad := 'ok=1\nno separator\n=novalue\nbad key=1\n'
	bp, be := config.parse_env_text(bad)
	println('bad pairs=${bp.len} errs=${be.len}')
	mut j := 0
	for j < be.len {
		println('  ${be[j]}')
		j++
	}

	// 行号从 1 开始：第 2、3、4 行分别报错
	line2 := strings.contains(be[0], 'line 2')
	println('first_err_line2=$line2')

	// CRLF 与 BOM（本子集没有 \x 转义，用 from_codepoint 造 U+FEFF）
	bom := strings.from_codepoint(65279) + 'port=9\r\n'
	sp, se := config.parse_env_text(bom)
	println('bom pairs=${sp.len} errs=${se.len} key=${sp[0].key} value=${sp[0].value}')

	// parse_int
	n1, k1 := config.parse_int('42')
	n2, k2 := config.parse_int('-42')
	n3, k3 := config.parse_int('+7')
	n4, k4 := config.parse_int('  12  ')
	n5, k5 := config.parse_int('')
	n6, k6 := config.parse_int('1x')
	n7, k7 := config.parse_int('-')
	println('int 42=$n1/$k1 -42=$n2/$k2 +7=$n3/$k3 spaces=$n4/$k4')
	println('int empty=$n5/$k5 junk=$n6/$k6 bare=$n7/$k7')

	// parse_bool
	b1, q1 := config.parse_bool('1')
	b2, q2 := config.parse_bool('TRUE')
	b3, q3 := config.parse_bool(' yes ')
	b4, q4 := config.parse_bool('off')
	b5, q5 := config.parse_bool('maybe')
	println('bool 1=$b1/$q1 TRUE=$b2/$q2 yes=$b3/$q3 off=$b4/$q4')
	println('bool maybe=$b5/$q5')

	// key_valid
	kv1 := config.key_valid('db.host_1')
	kv2 := config.key_valid('log-level')
	kv3 := config.key_valid('a b')
	kv4 := config.key_valid('')
	println('key ok=$kv1 dash=$kv2 bad=$kv3 empty=$kv4')

	os.rm(file)
}
