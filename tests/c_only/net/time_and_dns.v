import net
import time

fn main() {
	// Time: shape only, so the expected output stays run-independent.
	now := time.now_ms()
	mono := time.mono_ms()
	println('now_positive=${now > 0}')
	println('mono_positive=${mono > 0}')
	start := time.mono_ms()
	time.sleep_ms(30)
	elapsed := time.mono_ms() - start
	println('slept_30=${elapsed >= 25}')

	// Resolver: the loopback literal is passed through, and a real name is
	// either resolved to four parts or reported as empty, never a crash.
	println('literal=' + net.resolve('127.0.0.1'))
	name := net.resolve('localhost')
	println('localhost_ok=${name != ""}')
}
