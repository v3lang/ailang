// 随机字节。系统源优先：Windows 走 `bcrypt.dll` 的 `BCryptGenRandom`（运行时动
// 态加载，不新增链接依赖），其它平台读 `/dev/urandom`。两者都拿不到时退回
// "时钟 + 计数器" 混合，值仍能互相区分，但不适合当密钥/口令用——模块只保证
// 有系统源时是密码学随机的。
module crypto.rand

fn C.v_random_hex(n i64) string

// hex 返回 n 字节随机数据的十六进制形式，长度恒为 2n；n 上限 4096。
pub fn hex(n int) string {
	return C.v_random_hex(i64(n))
}
