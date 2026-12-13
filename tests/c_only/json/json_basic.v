import json

fn main() {
	doc := '{"name":"vlang","ver":0.5,"ok":true,"n":42,"tags":["a","b","c"],"meta":{"arch":"x64","nulls":null}}'
	v, err := json.parse(doc)
	println('err=[$err]')
	println('kind=${v.kind_name()} len=${v.len()}')
	println('name=${v.get('name').as_string()} ver=${v.get('ver').as_float()}')
	println('ok=${v.get('ok').as_bool()} n=${v.get('n').as_int()}')
	println('has_meta=${v.has('meta')} has_zzz=${v.has('zzz')}')
	tags := v.get('tags')
	println('tags=${tags.len()} first=${tags.at(0).as_string()} last=${tags.at(2).as_string()}')
	println('arch=${v.get('meta').get('arch').as_string()}')
	println('nulls=${v.get('meta').get('nulls').is_null()}')
	println('int_kind=${v.get('n').kind_name()} float_kind=${v.get('ver').kind_name()}')

	// 往返：同样的树必须得到同样的文本
	println(v.str())
	println(json.encode(v))

	// 从零构建
	mut obj := json.empty_object()
	obj.set('t', json.of_string('x'))
	mut arr := json.empty_array()
	arr.push(json.of_int(1))
	arr.push(json.of_float(2.5))
	arr.push(json.nullv())
	obj.set('a', arr)
	obj.set('b', json.of_bool(false))
	println(obj.str())
	println('order=${obj.keys()[0]},${obj.keys()[1]}')

	// 浮点整数部分必须带小数点：2.0 -> 2.0，不是 2
	println(json.of_float(2.0).str())
	println(json.of_float(-0.5).str())
	println(json.of_int(-7).str())

	// 转义往返：引号、反斜杠、换行、两字节与三字节的 UTF-8
	mut esc := json.empty_object()
	esc.set('q', json.of_string('a"b'))
	esc.set('bs', json.of_string('c\\d'))
	esc.set('nl', json.of_string('e\nf'))
	esc.set('two', json.of_string('é'))
	esc.set('three', json.of_string('中'))
	text := esc.str()
	println(text)
	back, err2 := json.parse(text)
	println('err2=[$err2] same=${back.get('q').as_string() == 'a"b'} nl=${back.get('nl').as_string() == 'e\nf'}')
	println('bs=${back.get('bs').as_string() == 'c\\d'} two=${back.get('two').as_string() == 'é'} three=${back.get('three').as_string() == '中'}')

	// \uXXXX 与代理对
	uni, err3 := json.parse('"A\\u00e9\\u4e2d\\ud83d\\ude00"')
	println('err3=[$err3] uni=$uni len=${uni.str().len}')

	// 错误文本全部来自 messages.v
	_, e1 := json.parse('{1:2}')
	println(e1)
	_, e2 := json.parse('[1,2')
	println(e2)
	_, e3 := json.parse('1 2')
	println(e3)
	_, e4 := json.parse('"abc')
	println(e4)
	_, e5 := json.parse('tru')
	println(e5)
	_, e6 := json.parse('01x')
	println(e6)

	// 深度上限 64
	mut deep := ''
	for i := 0; i < 70; i++ {
		deep = deep + '['
	}
	_, e7 := json.parse(deep)
	println(e7)
}
