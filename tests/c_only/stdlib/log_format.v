import log

fn main() {
	// 固定时间戳：Unix 纪元、2025-12-06 05:46:40 UTC、2023-11-14 22:13:20 UTC
	println(log.timestamp_text(0))
	println(log.timestamp_text(1765000000))
	println(log.timestamp_text(1700000000))
	println(log.timestamp_text(-5))

	// 闰年与月份边界
	println(log.timestamp_text(1709164800))
	println(log.timestamp_text(1704067200))

	d := log.civil_from_days(20639)
	println('${d.year}-${d.month}-${d.day}')

	plain := log.new_logger('app')
	println(plain.line_at(log.level_info, 'hello', 1765000000))
	println(plain.line_at(log.level_warn, 'careful', 0))
	println(plain.line_at(log.level_debug, 'detail', 0))

	mut bare := log.new_logger('')
	println(bare.line_at(log.level_error, 'boom', 1765000000))

	mut nots := log.new_logger('svc')
	nots.set_timestamps(false)
	println(nots.line_at(log.level_info, 'no clock', 0))

	// UTC+8 的偏移只影响渲染
	mut shifted := log.new_logger('cn')
	shifted.set_utc_offset(28800)
	println(shifted.line_at(log.level_info, 'local', 1765000000))

	println(log.level_name(log.level_debug))
	println(log.level_name(log.level_info))
	println(log.level_name(log.level_warn))
	println(log.level_name(log.level_error))
	println(log.level_name(9))

	// 级别过滤：默认 info，debug 不输出；调到 error 后 info/warn 也不输出
	mut filter := log.new_logger('f')
	println('debug_on=${filter.enabled(log.level_debug)} info_on=${filter.enabled(log.level_info)}')
	filter.set_level(log.level_error)
	println('warn_on=${filter.enabled(log.level_warn)} error_on=${filter.enabled(log.level_error)}')
	println('prefix=${filter.line_at(log.level_error, 'x', 0)}')

	// 真正写出（不带时间戳，输出稳定）
	mut emitter := log.new_logger('out')
	emitter.set_timestamps(false)
	emitter.debug('hidden')
	emitter.info('visible')
	emitter.set_level(log.level_error)
	emitter.warn('hidden too')
	emitter.error('last')
}

