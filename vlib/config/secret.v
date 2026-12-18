// 密钥：生成、落盘、脱敏。
//
// 原则：**密钥不进 `.env`**。配置文件会被提交、会进镜像、会在排查时被贴到聊天
// 窗口里；密钥只从环境变量或独立密钥文件读。密钥文件由 `load_or_create_secret`
// 首次生成（32 字节 = 64 个 hex 字符），之后原样加载，同一个路径反复调用不会换值
// —— 换了值等于把所有会话踢下线。
//
// 随机源来自 `crypto.rand`（Windows `BCryptGenRandom` / 其它平台 `/dev/urandom`）。
// 两条系统源都拿不到时它会退回时钟混合同计数器，那种值只够区分不同实例，不够当
// 签名密钥；`secret_ok` 只能看长度，看不出随机源质量，上线前要自己确认一台机器
// 上 `gen_secret(8)` 连续两次不同。
module config

import crypto.rand
import os
import strings

// gen_secret 生成 `nbytes` 字节随机数据的十六进制串（长度 2n）；不足 16 字节按
// 16 字节算，最多 4096 字节（`rand.hex` 的上限）。
pub fn gen_secret(nbytes int) string {
	mut n := nbytes
	if n < 16 {
		n = 16
	}
	if n > 4096 {
		n = 4096
	}
	return rand.hex(n)
}

// load_or_create_secret 读密钥文件；不存在就生成并写入（末尾带换行）。
// 返回 (secret, err)，err 非空时 secret 为 ''。
// 目录不会自动创建 —— 想自动建目录先 `os.mkdir_all(dir)`。
pub fn load_or_create_secret(path string, nbytes int) (string, string) {
	if os.exists(path) {
		text := strings.trim_space(os.read_file(path))
		if text == '' {
			return '', fill(msg_secret_empty, 'path', path)
		}
		return text, ''
	}
	secret := gen_secret(nbytes)
	os.write_file(path, secret + '\n')
	return secret, ''
}

// secret_ok 只判断长度：32 个字符（16 字节 hex）是下限，短于这个基本等于没加盐。
pub fn secret_ok(value string) bool {
	return value.len >= 32
}

// is_secret_key 猜这个键是不是敏感值：名字里带 secret/password/passwd/token/
// private，或者以 key 结尾（api_key、session_key）。用于脱敏，不用于安全判断。
pub fn is_secret_key(key string) bool {
	k := strings.to_lower(key)
	if strings.contains(k, 'secret') || strings.contains(k, 'password') || strings.contains(k, 'passwd') || strings.contains(k, 'token') || strings.contains(k, 'private') {
		return true
	}
	return strings.ends_with(k, 'key')
}

// redact 返回可安全打印的值：敏感键只留长度，其余原样。
pub fn redact(s Settings, key string) string {
	v := s.str(key)
	if is_secret_key(key) {
		return '*** (${v.len})'
	}
	return v
}

// summary 生成一段给人看的快照描述，每行「键 = 值 (来源)」，敏感键脱敏。
pub fn (s Settings) summary() string {
	mut b := strings.new_builder(256)
	f := s.recent_file()
	b.writeln('config app=${s.app} env=${s.env} prefix=${s.prefix} file=$f loaded=${s.loaded.len}')
	keys := s.keys()
	mut i := 0
	for i < keys.len {
		k := keys[i]
		shown := redact(s, k)
		b.writeln('  $k = $shown (${s.origin(k)})')
		i++
	}
	return b.str()
}
