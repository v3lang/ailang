// i18n：CSV 多语对照表。一份表里 en/zh/ja 并排，缺格由 missing() 逐条列出，
// table() 打印对齐的对照表。期望输出同时验证回退链（zh-CN→zh、缺格→en→key）、
// 复数变体、`{0}` 插值、CSV 引号与转义，以及七条错误文案。
import i18n
import os
import strings

fn main() {
	mut b := strings.new_builder(512)
	b.write_string('key,en,zh,ja\n')
	b.write_string('# 注释行与空行都忽略\n')
	b.write_string('\n')
	b.write_string('greeting,Hello,你好,こんにちは\n')
	b.write_string('welcome,Welcome {0} to {1},欢迎 {0} 来到 {1},ようこそ {0} へ\n')
	b.write_string('items|one,{n} item,{n} 个条目,{n} 個\n')
	b.write_string('items|other,{n} items,{n} 个条目,{n} 個\n')
	b.write_string('farewell,"Bye, now",再见,\n')
	b.write_string('note,"say ""hi""",说“你好”,メモ\n')
	text := b.str()

	cat, err := i18n.load_text(text)
	println(cat.ok())
	println(cat.locale_count())
	println(cat.key_count())
	println(err == '')
	println(cat.tr('en', 'greeting'))
	println(cat.tr('zh', 'greeting'))
	println(cat.tr('ja', 'greeting'))
	println(cat.tr('zh-CN', 'greeting'))
	println(cat.tr('fr', 'greeting'))
	println(cat.tr('en', 'farewell'))
	println(cat.tr('ja', 'farewell'))
	println(cat.at('ja', 'farewell') == '')
	println(cat.tr('en', 'nope'))
	println(cat.tr_args('zh', 'welcome', ['小明', '西安']))
	println(cat.tr_args('en', 'welcome', ['Ann', 'Xi an']))
	println(cat.trn('en', 'items', 1))
	println(cat.trn('en', 'items', 3))
	println(cat.trn('zh', 'items', 1))
	println(cat.trn('en', 'note', 2))
	println(cat.tr('en', 'note'))
	println(cat.tr('zh', 'note'))
	println(cat.missing().len)
	println(cat.missing()[0])
	println(cat.coverage()[0])
	println(cat.coverage()[1])
	println(cat.coverage()[2])
	println(i18n.negotiate('fr-FR,zh-CN;q=0.9,en;q=0.5', cat.locales, 'en'))
	println(i18n.negotiate('de,ko', cat.locales, 'en'))

	lines := cat.table()
	for i := 0; i < lines.len; i++ {
		println(lines[i])
	}

	os.write_file('i18n_fixture.csv', text)
	cat2, err2 := i18n.load_file('i18n_fixture.csv')
	println(cat2.key_count())
	println(err2 == '')
	os.rm('i18n_fixture.csv')

	_, e1 := i18n.load_text('')
	println(e1)
	_, e2 := i18n.load_text('onlykey')
	println(e2)
	_, e3 := i18n.load_text('key,en\nk,v\nk,v2\n')
	println(e3)
	_, e4 := i18n.load_text('key,en\n,V\n')
	println(e4)
	_, e5 := i18n.load_text('key,en,en\nk,a,b\n')
	println(e5)
	_, e6 := i18n.load_text('key,en\nk,a,b\n')
	println(e6)
	_, e7 := i18n.load_file('no_such_table.csv')
	println(e7)
}
