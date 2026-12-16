// 常量传播必须尊重 `if` 分支里的重新赋值。
//
// 回归的是 viropt.py 的一处别名 bug：`then_env` 事先取了 `self.env` 的引用，
// 而嵌套 `if` 会把 `self.env` 换成新 dict，于是分支里的 `dir = up` 落在新 dict 上，
// 合并时看到 `then_env['dir']` 还是旧常量 `'ASC'`，就把 `dir` 折成了字面量，
// 函数返回值永远是 ASC（`vlib/orm` 的 `safe_order` 因此吞掉了 ORDER BY 的 DESC）。
import strings

fn order_dir(s string) string {
	mut dir := 'ASC'
	if s.len > 0 {
		up := strings.to_upper(s)
		if up != 'ASC' && up != 'DESC' {
			return 'fallback'
		}
		dir = up
	}
	return 'age ' + dir
}

// 三层嵌套：里层赋值要能穿过两层合并活到最外层。
fn deep(n int) string {
	mut tag := 'zero'
	if n > 0 {
		if n > 10 {
			tag = 'big'
		}
		tag = tag + '-pos'
	}
	return tag
}

fn main() {
	println(order_dir('DESC'))
	println(order_dir('asc'))
	println(order_dir('nope'))
	println(order_dir(''))
	println(deep(1))
	println(deep(20))
	println(deep(0))
}
