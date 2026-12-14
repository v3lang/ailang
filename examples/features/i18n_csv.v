// CSV 多语对照表：一份表里把所有语言按列排开，`table()` 打印对齐的对照视图，
// `missing()` 逐条列出漏翻的格子，`coverage()` 给每列覆盖率。
//
// 在仓库根目录编译运行：
//   python vlib\compiler\vcc.py examples\features\i18n_csv.v -o i18n_demo.exe
//   ./i18n_demo.exe
import i18n

fn main() {
	cat, err := i18n.load_file('examples/features/messages.csv')
	if err != '' {
		println('load failed: ' + err)
		return
	}

	lines := cat.table()
	for i := 0; i < lines.len; i++ {
		println(lines[i])
	}

	println('')
	cov := cat.coverage()
	for i := 0; i < cov.len; i++ {
		println(cov[i])
	}
	miss := cat.missing()
	println('missing: ' + '${miss.len}')
	for i := 0; i < miss.len; i++ {
		println('  ' + miss[i])
	}

	println('')
	println(cat.tr('zh', 'greeting'))
	println(cat.tr('ja', 'greeting'))
	println(cat.tr('zh-CN', 'nav.home'))
	println(cat.tr_args('zh', 'welcome', ['小明', '西安']))
	println(cat.trn('en', 'cart.items', 1))
	println(cat.trn('en', 'cart.items', 4))
	println(cat.trn('zh', 'cart.items', 4))
	println(cat.tr('en', 'error.network'))
	println(cat.tr('en', 'footer.note'))
	println(cat.tr('ja', 'beta.notice'))
}
