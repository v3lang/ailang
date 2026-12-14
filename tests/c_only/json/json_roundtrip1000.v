// JSON 1000 条记录往返：编码 → 解析 → 逐字段核对，只打印摘要（不打印全量）。
import json
import strings

const record_count = 1000

fn build_record(i int) json.Value {
	mut tags := json.empty_array()
	tags.push(json.of_string('t' + chr(97 + i % 5)))
	tags.push(json.of_string('n' + chr(97 + i % 3)))

	mut meta := json.empty_object()
	meta.set('odd', json.of_bool(i % 2 == 1))
	meta.set('bucket', json.of_int(i % 10))

	mut rec := json.empty_object()
	rec.set('id', json.of_int(i))
	rec.set('name', json.of_string('user-' + '${i}' + '-"quoted"'))
	rec.set('score', json.of_float(0.5 * (i % 7)))
	rec.set('tags', tags)
	rec.set('meta', meta)
	rec.set('note', json.nullv())
	return rec
}

fn main() {
	mut root := json.empty_array()
	mut i := 0
	for i < record_count {
		root.push(build_record(i))
		i = i + 1
	}

	text := json.encode(root)
	println('records=${root.len()} bytes=${text.len}')

	back, err := json.parse(text)
	if err != '' {
		println('parse failed: ' + err)
		return
	}
	println('parsed=${back.len()}')

	mut mismatches := 0
	mut id_sum := i64(0)
	mut odd_count := 0
	mut tag_total := 0
	mut sample := strings.new_builder(0)

	i = 0
	for i < record_count {
		rec := back.at(i)
		if rec.get('id').as_int() != i64(i) {
			mismatches = mismatches + 1
		}
		id_sum = id_sum + rec.get('id').as_int()

		want_name := 'user-' + '${i}' + '-"quoted"'
		if rec.get('name').as_string() != want_name {
			mismatches = mismatches + 1
		}

		want_score := 0.5 * (i % 7)
		if rec.get('score').as_float() != want_score {
			mismatches = mismatches + 1
		}

		if rec.get('meta').get('odd').as_bool() != (i % 2 == 1) {
			mismatches = mismatches + 1
		}
		if rec.get('meta').get('bucket').as_int() != i64(i % 10) {
			mismatches = mismatches + 1
		}
		if rec.get('tags').len() != 2 {
			mismatches = mismatches + 1
		} else if rec.get('tags').at(0).as_string() != 't' + chr(97 + i % 5) {
			mismatches = mismatches + 1
		}
		if !rec.get('note').is_null() {
			mismatches = mismatches + 1
		}

		if rec.get('meta').get('odd').as_bool() {
			odd_count = odd_count + 1
		}
		tag_total = tag_total + rec.get('tags').len()

		// 只留首尾两条做抽样，摘要仍然短
		if i == 0 || i == record_count - 1 {
			sample.write_string('[' + '${i}' + '] ' + json.encode(rec) + '\n')
		}
		i = i + 1
	}

	println('id_sum=${id_sum}')
	println('odd=${odd_count} tags=${tag_total}')
	println('mismatches=${mismatches}')
	print(sample.str())

	// 再编码一次，验证解析后的树能稳定重编码（与首次长度一致）
	again := json.encode(back)
	println('reencode_same_len=${again.len == text.len}')

	// 空数组与单条边界
	println('empty=' + json.encode(json.empty_array()))
	println('single=' + json.encode(build_record(7)))
}
