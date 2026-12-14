// SHA-256（FIPS 180-4）。轮函数放在运行时（`crt/funcs.c`）里：本子集完全没有
// 位运算（`& | ^ ~`），纯 V 写不出来。
//
// 一次性接口，入参是 C 字符串：正文里不能出现 NUL 字节，否则会在那里截断。
module crypto.sha256

fn C.v_sha256_hex(text string) string

// hexhash 返回入参的小写十六进制摘要，恒为 64 字符。
//
// ```v
// import crypto.sha256
// assert sha256.hexhash('abc') == 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
// ```
pub fn hexhash(text string) string {
	return C.v_sha256_hex(text)
}
