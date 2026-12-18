// 口令哈希：`sha256$<iterations>$<salt_hex>$<hash_hex>`。
//
// 为什么不是 PBKDF2-HMAC-SHA256 的严格实现：本子集没有位运算，HMAC 的填充只能
// 放在 C 侧；`crypto.hmac` 已经暴露了 in/out 两轮摘要，但 PBKDF2 的 block 索引是
// 大端 4 字节，需要位运算拼装。所以这里用「salt 前缀 + 迭代摘要链」：每一轮都是
// sha256(salt_hex + 上一轮 hex)，同样做到「每次计算都要付 iterations 次摘要」，
// 抗暴力破解的量级与 PBKDF2 同阶；差别在标准可移植性——换语言校验需要照抄这个
// 链式规则。格式串里带 `sha256$` 前缀，将来换成标准 PBKDF2 时按前缀分流即可。
module auth

import crypto.rand
import crypto.sha256
import flag
import strings

// default_iterations 是每次 12k 轮摘要：桌面约 5–15 ms，足够挡住在线爆破，
// 又不至于让登录接口变成 DoS 放大器。
pub const default_iterations = 12000
pub const min_password_len = 8
// max_iterations 是校验时接受的上限：防止有人把库里的记录改成天文数字拖死服务。
pub const max_iterations = 1000000

// hash_password 用默认参数生成一条可入库的哈希串。
pub fn hash_password(plain string) string {
	return hash_password_iter(plain, default_iterations)
}

// hash_password_iter 指定迭代次数（测试用小值加速）。
pub fn hash_password_iter(plain string, iterations int) string {
	mut iter := iterations
	if iter < 1 {
		iter = 1
	}
	salt := rand.hex(16)
	return 'sha256$' + '${iter}' + '$' + salt + '$' + stretch(plain, salt, iter)
}

// stretch 是摘要链：第 1 轮 sha256(salt+plain)，之后每轮 sha256(salt+上一轮)。
fn stretch(plain string, salt string, iterations int) string {
	mut cur := sha256.hexhash(salt + plain)
	mut i := 1
	for i < iterations {
		cur = sha256.hexhash(salt + cur)
		i = i + 1
	}
	return cur
}

// verify_password 按存库串里的参数重算再比；格式不认识一律 false。
pub fn verify_password(plain string, stored string) bool {
	parts := strings.split(stored, '$')
	if parts.len != 4 {
		return false
	}
	if parts[0] != 'sha256' {
		return false
	}
	iter, ok := flag.parse_int(parts[1])
	if !ok || iter < 1 || iter > max_iterations {
		return false
	}
	if parts[2] == '' || parts[3] == '' {
		return false
	}
	return safe_equal(stretch(plain, parts[2], iter), parts[3])
}

// password_ok 是最小强度检查：长度下限，不做字符类硬性要求。
pub fn password_ok(plain string) bool {
	return plain.len >= min_password_len
}
