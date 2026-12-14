// panic 终止进程，所以本用例拉子进程触发，主进程只比对子进程的 stderr 与“退出码非零”。
import os
import strings

fn boom(n int) int {
	if n > 0 {
		panic('boom ${n}')
	}
	return n
}

struct Guard {
	name string
}

fn (g Guard) check(ok bool) {
	if !ok {
		panic('guard ' + g.name + ' refused')
	}
}

fn run_child(mode string) {
	if mode == 'fn' {
		boom(7)
		println('unreachable')
		return
	}
	if mode == 'method' {
		g := Guard{
			name: 'outer'
		}
		g.check(false)
		println('unreachable')
		return
	}
	panic('')
}

fn main() {
	args := os.args()
	mut mode := ''
	mut child := false
	for a in args {
		if a == '--child' {
			child = true
		}
		if a == 'fn' || a == 'method' || a == 'empty' {
			mode = a
		}
	}
	if child {
		run_child(mode)
		return
	}
	me := os.executable()
	for m in ['fn', 'method', 'empty'] {
		log := 'panic_' + m + '.txt'
		os.system('"' + me + '" --child ' + m + ' > ' + log + ' 2>&1')
		println('[' + m + '] ' + strings.replace(os.read_file(log), chr(13), '').trim_space())
		os.rm(log)
	}
	println('parent survived')
}

