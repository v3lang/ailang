// `auth` 的口令部分：哈希格式、正确/错误口令、非法格式拒绝、强度检查、恒定比较。
import auth

fn main() {
	h := auth.hash_password_iter('correct horse', 50)
	println('prefix=${h.starts_with('sha256$')} len_ok=${h.len == 107}')
	h2 := auth.hash_password_iter('correct horse', 50)
	println('salt_differs=${h != h2}')
	println('verify_ok=${auth.verify_password('correct horse', h)}')
	println('verify_case=${auth.verify_password('Correct horse', h)}')
	println('verify_empty=${auth.verify_password('', h)}')
	println('verify_wrong_scheme=${auth.verify_password('x', 'md5\$1\$aa\$bb')}')
	println('verify_garbage=${auth.verify_password('x', 'nonsense')}')
	println('verify_zero_iter=${auth.verify_password('x', 'sha256\$0\$aa\$bb')}')
	println('verify_huge_iter=${auth.verify_password('x', 'sha256\$999999999\$aa\$bb')}')
	println('verify_empty_salt=${auth.verify_password('x', 'sha256\$10\$\$bb')}')
	println('strength8=${auth.password_ok('12345678')} strength7=${auth.password_ok('1234567')}')
	println('safe_same=${auth.safe_equal('abc', 'abc')} safe_diff=${auth.safe_equal('abc', 'abd')} safe_len=${auth.safe_equal('ab', 'abc')}')
	println('token_ok=${auth.is_token('vlang_sid')} token_dot=${auth.is_token('a.b-c_1')}')
	println('token_space=${auth.is_token('a b')} token_empty=${auth.is_token('')}')
}
