import config
import os
import strings

// 密钥：生成的形状、落盘的幂等、脱敏规则。
// 随机值本身不打印（金标要稳定），只断言长度、互异与字符集。

fn empty_env(key string) string {
	return ''
}

fn hex_only(text string) bool {
	mut i := 0
	for i < text.len {
		c := strings.byte_at(text, i)
		ok := (c >= 48 && c <= 57) || (c >= 97 && c <= 102)
		if !ok {
			return false
		}
		i++
	}
	return text.len > 0
}

fn main() {
	s1 := config.gen_secret(32)
	r2 := config.gen_secret(32)
	println('len=${s1.len} hex=${hex_only(s1)} distinct=${s1 != r2}')

	small := config.gen_secret(4)
	println('small len=${small.len}')

	// 落盘：第一次生成，第二次原样读回
	file := 'cfg_secret.key'
	first, e1 := config.load_or_create_secret(file, 32)
	println('created len=${first.len} err=[$e1] exists=${os.exists(file)}')
	second, e2 := config.load_or_create_secret(file, 32)
	println('reloaded same=${first == second} len=${second.len} err=[$e2]')
	content := strings.trim_space(os.read_file(file))
	println('file content same=${content == first}')

	// 空文件视为损坏，不覆盖
	empty_file := 'cfg_secret_empty.key'
	os.write_file(empty_file, '\n')
	_, e3 := config.load_or_create_secret(empty_file, 32)
	println('empty err=[$e3]')

	// 长度下限
	t31 := '0123456789abcdef0123456789abcde'
	t32 := '0123456789abcdef0123456789abcdef'
	println('ok 31=${config.secret_ok(t31)} 32=${config.secret_ok(t32)} empty=${config.secret_ok('')}')

	// 敏感键识别
	ks := ['session_secret', 'db.password', 'api_key', 'auth.token', 'tls.private']
	kn := ['port', 'db.host', 'log_level']
	mut i := 0
	for i < ks.len {
		println('secret ${ks[i]}=${config.is_secret_key(ks[i])}')
		i++
	}
	mut j := 0
	for j < kn.len {
		println('plain ${kn[j]}=${config.is_secret_key(kn[j])}')
		j++
	}

	// 脱敏与 summary
	s := config.new_settings_with('demo', 'dev', '', empty_env)
	s2 := s.with_default('port', '8080')
	s3 := s2.with_default('db.password', 'hunter2')
	dp := config.redact(s3, 'db.password')
	pp := config.redact(s3, 'port')
	println('redact password=$dp port=$pp')
	println(s3.summary())

	os.rm(file)
	os.rm(empty_file)
}
