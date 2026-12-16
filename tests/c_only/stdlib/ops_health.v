// ops：健康检查 / 限流 / 超时与优雅停止的粘合层，全部脱网可测。
import net.http
import ops
import veb

fn req_of(method string, target string) http.Request {
	head := method + ' ' + target + ' HTTP/1.1\nHost: x\n\n'
	r, _e := http.parse_request(head)
	return r
}

fn show(label string, r http.Response) {
	println(label + ' status=' + '${r.status}' + ' body=[' + r.body + '] cc=' + r.header('Cache-Control') + ' retry=' + r.header('Retry-After'))
}

fn main() {
	// 健康 / 就绪
	mut app := veb.new_app()
	app.get('/healthz', ops.health())
	app.get('/readyz', ops.ready(true))
	app.get('/busy', ops.ready(false))
	show('health', app.dispatch(req_of('GET', '/healthz')))
	show('ready', app.dispatch(req_of('GET', '/readyz')))
	show('busy', app.dispatch(req_of('GET', '/busy')))

	// 分桶键：peer 优先，去端口；再退 X-Forwarded-For 首段；都没有给 '-'
	mut plain := req_of('GET', '/')
	println('key_empty=[' + ops.client_key(plain) + ']')
	plain.peer = '192.168.1.5:53412'
	println('key_peer=[' + ops.client_key(plain) + ']')
	mut xff := req_of('GET', '/')
	mut no_peer := req_of('GET', '/')
	no_peer.headers << http.Header{
		name: 'X-Forwarded-For'
		value: ' 10.0.0.7 , 10.0.0.8'
	}
	println('key_xff=[' + ops.client_key(no_peer) + '] ipv6ish=[' + ops.client_key(xff) + ']')

	// 令牌桶：容量 3、每 1000ms 补 1
	capacity := 3
	refill := 1000
	mut tokens := 0
	mut last := i64(0)
	mut allowed := 0
	mut denied := 0
	// 首次调用：满桶放行，剩 2
	mut ok := false
	tokens, last, ok = ops.allow(tokens, last, 1000, capacity, refill)
	println('first tokens=' + '${tokens}' + ' last=' + '${last}' + ' ok=' + '${ok}')
	// 同一时刻连打 3 次：2 次放行，第 3 次被拒
	mut i := 0
	for i < 3 {
		tokens, last, ok = ops.allow(tokens, last, 1000, capacity, refill)
		if ok {
			allowed = allowed + 1
		} else {
			denied = denied + 1
		}
		i = i + 1
	}
	println('burst allowed=' + '${allowed}' + ' denied=' + '${denied}' + ' tokens=' + '${tokens}')
	// 等 1 秒补 1 个：放行 1 次后又空
	tokens, last, ok = ops.allow(tokens, last, 2000, capacity, refill)
	println('after_1s ok=' + '${ok}' + ' tokens=' + '${tokens}')
	tokens, last, ok = ops.allow(tokens, last, 2000, capacity, refill)
	println('after_1s_again ok=' + '${ok}' + ' tokens=' + '${tokens}')
	// 长时间空闲后不会超过容量
	mut ok2 := false
	tokens, last, ok2 = ops.allow(0, 2000, 60000, capacity, refill)
	println('full_again ok=' + '${ok2}' + ' tokens=' + '${tokens}')
	// 容量与补速率的边界：capacity<1 当 1，refill<1 当 1
	mut t3 := 0
	mut l3 := i64(0)
	mut o3 := false
	t3, l3, o3 = ops.allow(0, 100, 100, 0, 0)
	println('edge_capacity tokens=' + '${t3}')

	// Retry-After：没令牌时按补速向上取整到秒
	println('retry_empty=' + '${ops.retry_after_sec(0, 2000, 2500, 1000)}' + ' retry_now=' + '${ops.retry_after_sec(0, 2000, 3000, 1000)}' + ' retry_have=' + '${ops.retry_after_sec(1, 2000, 2500, 1000)}')
	show('429', ops.too_many(2))

	// 运行时长文本
	println('uptime=' + ops.uptime_text(0) + '|' + ops.uptime_text(45000) + '|' + ops.uptime_text(3661000) + '|' + ops.uptime_text(90061000))

	// 服务端结构：默认不设超时、未停止；set_timeout 生效
	mut srv := http.Server{}
	println('srv_default timeout=' + '${srv.timeout_ms}' + ' stopped=' + '${srv.stopped}')
	srv.set_timeout(2500)
	println('srv_set timeout=' + '${srv.timeout_ms}')

	// 纯解析出来的请求没有对端地址
	println('peer_default=[' + req_of('GET', '/').peer + ']')
}
