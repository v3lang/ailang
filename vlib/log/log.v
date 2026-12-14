module log

import time
import strings

// P4 基础库：带级别与时间戳的日志。
//
// 设计口径：
//   - 级别是整数，`level_debug < level_info < level_warn < level_error`；
//     `emit` 只在 `level >= logger.level` 时输出，默认 level_info；
//   - 时间戳由 `timestamp_text(unix 秒)` 生成，纯函数、可测；不想带时间就
//     `set_timestamps(false)`；
//   - 默认写 stdout，`set_stderr(true)` 改走 stderr（诊断日志走 stderr 是惯例）；
//   - 没有全局 logger（子集没有可变全局状态），调用方自己持有 `Logger`。
//
// 时间换算用 Howard Hinnant 的 civil_from_days，只依赖 64 位整数除法，
// 不查表、不依赖 libc 的 localtime，因此在 Windows/POSIX 上结果一致。

pub const level_debug = 0
pub const level_info = 1
pub const level_warn = 2
pub const level_error = 3

// Date is the civil date a Unix day number maps to.
pub struct Date {
pub mut:
	year  int
	month int
	day   int
}

// Logger is one logging channel: level filter, prefix, timestamp switch.
pub struct Logger {
pub mut:
	level      int
	prefix     string
	timestamps bool
	to_stderr  bool
	// offset_seconds shifts the printed clock away from UTC (e.g. 28800 for
	// UTC+8). It only affects rendering; `timestamp_text` stays pure UTC.
	offset_seconds int
	// request_id is stamped on every structured line so one request's logs can
	// be pulled out of a stream; '' means "no id".
	request_id string
}

// new_logger returns a stdout logger at level_info with timestamps on.
pub fn new_logger(prefix string) Logger {
	return Logger{
		level:      level_info
		prefix:     prefix
		timestamps: true
	}
}

pub fn (mut l Logger) set_level(level int) {
	l.level = level
}

pub fn (mut l Logger) set_prefix(prefix string) {
	l.prefix = prefix
}

pub fn (mut l Logger) set_timestamps(on bool) {
	l.timestamps = on
}

pub fn (mut l Logger) set_stderr(on bool) {
	l.to_stderr = on
}

// set_utc_offset shifts printed timestamps by `secs` seconds (e.g. 28800 for
// UTC+8). The default 0 keeps the documented UTC rendering.
pub fn (mut l Logger) set_utc_offset(secs int) {
	l.offset_seconds = secs
}

// enabled reports whether a message at `level` would be written.
pub fn (l Logger) enabled(level int) bool {
	return level >= l.level
}

// level_name maps a level constant to its label; unknown levels render `LEVEL`.
pub fn level_name(level int) string {
	if level == level_debug {
		return label_debug
	}
	if level == level_info {
		return label_info
	}
	if level == level_warn {
		return label_warn
	}
	if level == level_error {
		return label_error
	}
	return 'LEVEL'
}

// pad2 left-pads 0..99 with a zero.
fn pad2(n int) string {
	if n < 0 {
		return '00'
	}
	if n < 10 {
		return '0' + '${n}'
	}
	return '${n}'
}

// pad4 left-pads a year to four digits.
fn pad4(n int) string {
	if n >= 1000 {
		return '${n}'
	}
	if n >= 100 {
		return '0' + '${n}'
	}
	if n >= 10 {
		return '00' + '${n}'
	}
	return '000' + '${n}'
}

// civil_from_days converts a day number since 1970-01-01 to a civil date.
pub fn civil_from_days(days i64) Date {
	mut d := days
	if d < 0 {
		d = 0
	}
	z := d + 719468
	era := z / 146097
	doe := z - era * 146097
	yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
	y := yoe + era * 400
	doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	mp := (5 * doy + 2) / 153
	day := doy - (153 * mp + 2) / 5 + 1
	mut m := mp + 3
	if mp >= 10 {
		m = mp - 9
	}
	mut year := y
	if m <= 2 {
		year = y + 1
	}
	return Date{
		year:  int(year)
		month: int(m)
		day:   int(day)
	}
}

// timestamp_text renders Unix seconds as `YYYY-MM-DD HH:MM:SS` (UTC).
pub fn timestamp_text(ts i64) string {
	mut secs := ts
	if secs < 0 {
		secs = 0
	}
	days := secs / 86400
	rem := secs % 86400
	hour := int(rem / 3600)
	minute := int((rem % 3600) / 60)
	second := int(rem % 60)
	date := civil_from_days(days)
	mut b := strings.new_builder(24)
	b.write_string(pad4(date.year))
	b.write_string('-')
	b.write_string(pad2(date.month))
	b.write_string('-')
	b.write_string(pad2(date.day))
	b.write_string(' ')
	b.write_string(pad2(hour))
	b.write_string(':')
	b.write_string(pad2(minute))
	b.write_string(':')
	b.write_string(pad2(second))
	return b.str()
}

// timestamp_now is timestamp_text for the current wall clock.
pub fn timestamp_now() string {
	return timestamp_text(time.unix())
}

// line_at renders one log line with an explicit timestamp (testable).
pub fn (l Logger) line_at(level int, msg string, ts i64) string {
	mut b := strings.new_builder(96)
	if l.timestamps {
		b.write_string('[')
		b.write_string(timestamp_text(ts + i64(l.offset_seconds)))
		b.write_string('] ')
	}
	b.write_string('[')
	b.write_string(level_name(level))
	b.write_string('] ')
	if l.prefix != '' {
		b.write_string(l.prefix)
		b.write_string(': ')
	}
	b.write_string(msg)
	return b.str()
}

// line renders one log line with the current time.
pub fn (l Logger) line(level int, msg string) string {
	return l.line_at(level, msg, time.unix())
}

fn (mut l Logger) write(level int, msg string) {
	if !l.enabled(level) {
		return
	}
	text := l.line(level, msg)
	if l.to_stderr {
		eprintln(text)
	} else {
		println(text)
	}
}

pub fn (mut l Logger) debug(msg string) {
	l.write(level_debug, msg)
}

pub fn (mut l Logger) info(msg string) {
	l.write(level_info, msg)
}

pub fn (mut l Logger) warn(msg string) {
	l.write(level_warn, msg)
}

pub fn (mut l Logger) error(msg string) {
	l.write(level_error, msg)
}
