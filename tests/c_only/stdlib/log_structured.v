import log

fn main() {
	// 固定时间戳，输出稳定：2025-12-06 05:46:40 UTC
	ts := i64(1765000000)
	mut l := log.new_logger('api')
	l.set_request_id('req-7')

	// 文本形态：值能不加引号就不加
	println(l.line_fields_at(log.level_info, 'handled', [
		log.field('method', 'GET'),
		log.field('path', '/users/7'),
		log.field('status', '200'),
		log.field('ms', '12'),
	], ts))

	// 需要引号：空格、引号、换行、反斜杠
	println(l.line_fields_at(log.level_warn, 'retry', [
		log.field('reason', 'upstream said "slow"'),
		log.field('detail', 'line1\nline2'),
		log.field('path', 'a\\b'),
	], ts))

	// 没设 request id 时，字段里不出现 request_id
	mut plain := log.new_logger('')
	println(plain.line_fields_at(log.level_error, 'boom', [log.field('code', 'E42')], ts))

	// JSON 形态：字段保序，可重复键；控制字符走 \u00XX
	println(l.json_fields_at(log.level_info, 'handled', [
		log.field('method', 'GET'),
		log.field('path', '/users/7'),
	], ts))

	println(l.json_fields_at(log.level_warn, 'retry', [
		log.field('reason', 'upstream said "slow"'),
		log.field('detail', 'line1\nline2'),
		log.field('ctrl', 'bell:' + chr(7)),
		log.field('dup', '1'),
		log.field('dup', '2'),
	], ts))

	// 无前缀、无时间戳的 JSON：ts 为空串，prefix 成员整个省掉
	mut bare := log.new_logger('')
	bare.set_timestamps(false)
	println(bare.json_fields_at(log.level_debug, 'tick', [], ts))

	// UTC+8 偏移只改渲染
	mut cn := log.new_logger('cn')
	cn.set_utc_offset(28800)
	println(cn.json_fields_at(log.level_info, 'local', [], ts))

	// 纯函数：引号策略与 ISO 时间
	println(log.quote_text('plain'))
	println(log.quote_text('with space'))
	println(log.quote_text(''))
	println(log.quote_text('a=b,c'))
	println(log.quote_json('tab\there'))
	println(log.iso_utc(0))
	println(log.iso_utc(1700000000))
	println(log.iso_utc(-5))

	// 请求 ID 可清空
	l.set_request_id('')
	println(l.line_fields_at(log.level_info, 'cleared', [], ts))

	// 真正写出（无时间戳，输出稳定）：文本行与 JSON 行，都受级别过滤
	mut emitter := log.new_logger('out')
	emitter.set_timestamps(false)
	emitter.set_request_id('r9')
	emitter.emit(log.level_info, 'text line', [log.field('k', 'v')])
	emitter.emit(log.level_debug, 'filtered', [])
	emitter.emit_json(log.level_warn, 'json line', [log.field('n', '1')])
	emitter.set_stderr(true)
	emitter.set_level(log.level_error)
	emitter.emit_json(log.level_warn, 'filtered too', [])
	emitter.emit(log.level_error, 'to stderr', [])
}

