// HMAC-SHA256（RFC 2104）。内层/外层填充与两轮摘要都在运行时里做，
// 本模块只是薄壳，理由同 `crypto.sha256`：本子集没有位运算。
//
// 超过一个块（64 字节）的 key 会先被摘要压缩，这一步运行时已经处理。
module crypto.hmac

import strings

fn C.v_hmac_sha256_hex(key string, text string) string

// hex 返回 keyed digest 的小写十六进制，恒为 64 字符。
//
// ```v
// import crypto.hmac
// assert hmac.hex('Jefe', 'what do ya want for nothing?') == '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'
// ```
pub fn hex(key string, text string) string {
	return C.v_hmac_sha256_hex(key, text)
}

// verify 把 text 重算一遍再与 hexdigest 比。长度不同立刻 false，
// 其余按恒定工作量逐字节比较（不按差异提前退出）。
pub fn verify(key string, text string, hexdigest string) bool {
	got := hex(key, text)
	if got.len != hexdigest.len {
		return false
	}
	mut diff := 0
	for i := 0; i < got.len; i++ {
		if strings.byte_at(got, i) != strings.byte_at(hexdigest, i) {
			diff = diff + 1
		}
	}
	return diff == 0
}
