import net
import strings
import time

// One bound pair on loopback: send/recv, peer addressing, burst order,
// truncation, host-name resolution, receive timeout and a rejected address.
fn main() {
	mut a := net.udp_bind('127.0.0.1', 0)
	mut b := net.udp_bind('127.0.0.1', 0)
	println('bind_a=${a.ok()}')
	println('bind_b=${b.ok()}')
	if !a.ok() || !b.ok() {
		println('abort')
		return
	}
	ap := a.local_port()
	bp := b.local_port()
	println('port_a=${ap > 0}')
	println('port_b=${bp > 0}')
	println('port_distinct=${ap != bp}')

	println('send_len=${a.send_to('ping', '127.0.0.1', bp)}')
	b.set_timeout(2000)
	println('recv=${b.recv_from(64)}')

	peer := b.peer()
	has_prefix := peer.starts_with('127.0.0.1:')
	want_peer := '127.0.0.1:${ap}'
	println('peer_prefix=${has_prefix}')
	println('peer_match=${peer == want_peer}')

	println('reply_len=${b.send_to('pong', '127.0.0.1', ap)}')
	a.set_timeout(2000)
	println('reply=${a.recv_from(64)}')
	want_back := '127.0.0.1:${bp}'
	println('reply_peer_match=${a.peer() == want_back}')

	a.send_to('d1', '127.0.0.1', bp)
	a.send_to('d2', '127.0.0.1', bp)
	a.send_to('d3', '127.0.0.1', bp)
	println('burst1=${b.recv_from(64)}')
	println('burst2=${b.recv_from(64)}')
	println('burst3=${b.recv_from(64)}')

	a.send_to('abcdefgh', '127.0.0.1', bp)
	println('trunc=${b.recv_from(3)}')

	long := strings.repeat('xy', 100)
	println('long_len=${a.send_to(long, '127.0.0.1', bp)}')
	println('long_match=${b.recv_from(512) == long}')

	println('host_len=${a.send_to('hi', 'localhost', bp)}')
	println('host_recv=${b.recv_from(64)}')

	mut c := net.udp_bind('127.0.0.1', 0)
	c.set_timeout(60)
	start := time.mono_ms()
	empty := c.recv_from(32)
	println('timeout_empty=${empty == ''}')
	println('timeout_fast=${time.elapsed_ms(start) < 2000}')

	bad := net.udp_bind('999.999.999.999', 0)
	println('bad_ok=${bad.ok()}')
	println('bad_err=${bad.err() != ''}')

	a.close()
	b.close()
	c.close()
}
