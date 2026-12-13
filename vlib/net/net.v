module net

// P3 OS 层的最小 TCP：监听、接受、连接、写、按行/按块读、超时、关闭。
//
// 只搬文本：运行时的 FFI 只有标量与 NUL 结尾字符串两种搬运方式，所以
// `read_line` 读到换行为止（去掉 CRLF），`read_upto` 读一次最多 max 字节。
// 二进制协议要么自己切块按长度读，要么等 `chan []u8` 那类语法级能力。
//
// 失败不抛异常：构造函数返回 h <= 0 的句柄，`ok()` 为 false，`error_text()`
// 把句柄里的错误码翻成 catalog 文案（文案在 crt/messages.h）。
//
// 起线程前先 `runtime.use_threadsafe_alloc()`，否则共享堆上的分配没有加锁。

fn C.v_net_init() i64
fn C.v_net_resolve(host string) string
fn C.v_net_tcp_listen(host string, port i64, backlog i64) i64
fn C.v_net_tcp_accept(ls i64) i64
fn C.v_net_tcp_connect(host string, port i64) i64
fn C.v_net_send(h i64, text string) i64
fn C.v_net_recv_line(h i64, max i64) string
fn C.v_net_recv_upto(h i64, max i64) string
fn C.v_net_timeout(h i64, ms i64) i64
fn C.v_net_close(h i64) void
fn C.v_net_error(code i64) string

// TcpListener owns a listening socket.
pub struct TcpListener {
pub:
	h i64
}

// TcpConn owns one connected socket.
pub struct TcpConn {
pub:
	h i64
}

// init starts the platform socket layer. Idempotent; `listen`/`connect` call it
// implicitly, so programs rarely need it.
pub fn init() bool {
	return C.v_net_init() == 0
}

// resolve turns a host name into a dotted-quad address ("" when it fails).
pub fn resolve(host string) string {
	return C.v_net_resolve(host)
}

// listen binds and listens on host:port with a backlog of 128.
pub fn listen(host string, port int) TcpListener {
	return TcpListener{
		h: C.v_net_tcp_listen(host, i64(port), 128)
	}
}

// ok reports whether the handle is usable.
pub fn (l TcpListener) ok() bool {
	return l.h > 0
}

// err returns the catalog text for this handle's failure code.
pub fn (l TcpListener) err() string {
	return C.v_net_error(l.h)
}

// accept blocks until one connection arrives; an unusable handle returns h <= 0.
pub fn (l TcpListener) accept() TcpConn {
	return TcpConn{
		h: C.v_net_tcp_accept(l.h)
	}
}

pub fn (l TcpListener) close() {
	C.v_net_close(l.h)
}

// connect opens a TCP connection to host:port.
pub fn connect(host string, port int) TcpConn {
	return TcpConn{
		h: C.v_net_tcp_connect(host, i64(port))
	}
}

pub fn (c TcpConn) ok() bool {
	return c.h > 0
}

pub fn (c TcpConn) err() string {
	return C.v_net_error(c.h)
}

// write sends the whole string; it returns the byte count or a negative code.
pub fn (c TcpConn) write(text string) int {
	return int(C.v_net_send(c.h, text))
}

// read_line reads up to the next newline (CRLF trimmed) or 4096 bytes.
pub fn (c TcpConn) read_line() string {
	return C.v_net_recv_line(c.h, 4096)
}

// read_upto performs one receive of at most max bytes.
pub fn (c TcpConn) read_upto(max int) string {
	return C.v_net_recv_upto(c.h, i64(max))
}

// set_timeout bounds subsequent blocking reads, in milliseconds.
pub fn (c TcpConn) set_timeout(ms int) bool {
	return C.v_net_timeout(c.h, i64(ms)) > 0
}

pub fn (c TcpConn) close() {
	C.v_net_close(c.h)
}

// error_text maps a negative code returned by write/read to catalog text.
pub fn error_text(code int) string {
	return C.v_net_error(i64(code))
}
