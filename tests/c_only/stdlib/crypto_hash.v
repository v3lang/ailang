// crypto：SHA-256 / HMAC-SHA256 / 随机字节 / keyed digest 校验。
// 前四行步长覆盖标准向量（FIPS 180-4、RFC 4231），1,000 字节 'a' 与 80 字节 key
// 两例由本机 Python hashlib 对照生成：前者跨 16 个块、后者走 key 压缩分支。
import crypto.hmac
import crypto.rand
import crypto.sha256
import strings

fn main() {
	println(sha256.hexhash(''))
	println(sha256.hexhash('abc'))
	println(sha256.hexhash('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'))
	println(sha256.hexhash(strings.repeat('a', 1000)))
	println(sha256.hexhash('vlang'))
	println(hmac.hex('Jefe', 'what do ya want for nothing?'))
	println(hmac.hex(strings.repeat('k', 80), 'abc'))
	println(hmac.hex('key', 'The quick brown fox jumps over the lazy dog'))

	r1 := rand.hex(16)
	r2 := rand.hex(16)
	println(r1.len)
	println(r1 != r2)
	println(is_hex(r1))
	println(rand.hex(0).len)

	println(hmac.verify('key', 'The quick brown fox jumps over the lazy dog', 'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8'))
	println(hmac.verify('key', 'The quick brown fox jumps over the lazy dog', 'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd9'))
	println(hmac.verify('key', 'short', 'f7bc'))
}

// is_hex 只检查小写十六进制字符：随机源回传的格式门禁。
fn is_hex(s string) bool {
	mut ok := true
	for i := 0; i < s.len; i++ {
		c := strings.byte_at(s, i)
		is_digit := c >= 48 && c <= 57
		is_letter := c >= 97 && c <= 102
		if !is_digit && !is_letter {
			ok = false
		}
	}
	return ok
}
