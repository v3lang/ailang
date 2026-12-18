// 配置示例（P5 第八项配套）：环境变量 + `.env` 文件 + 命令行三层。
//
// 优先级（高 -> 低）：
//   1. 命令行 flag（代码里落到 `set` 层）
//   2. 环境变量 `DEMO_<KEY>`（大写、点与横线变下划线）
//   3. `config/demo.env` 与 `config/demo.<env>.env`（后者覆盖前者）
//   4. 代码里的 `with_default`
//
// 密钥不进 `.env`：先看 `DEMO_SESSION_SECRET`，没有再落到 `config/demo.secret`
// （首次运行自动生成 32 字节），summary 里只显示长度。
//
// 构建（在仓库根执行）：
//   python vlib/compiler/vcc.py examples/config/main.v -o examples/config/config-demo.exe
// 运行：
//   examples\config\config-demo.exe
//   examples\config\config-demo.exe -env prod
//   examples\config\config-demo.exe -port 7070 -log-level trace
module main

import config
import flag
import os

const app_name = 'demo'

fn exit_with(msg string, code int) {
	println(msg)
	os.exit(code)
}

fn main() {
	mut fs := flag.new_flagset('config-demo')
	fs.int_flag('port', 0, 'HTTP port (0 = use config value)')
	fs.string_flag('env', 'dev', 'environment: dev / prod / test')
	fs.string_flag('config-dir', 'config', 'directory holding <app>.env')
	fs.string_flag('log-level', '', 'override log_level')
	if !fs.parse_os_args() {
		exit_with(fs.error(), 2)
	}

	env := fs.get_string('env')
	dir := fs.get_string('config-dir')

	base := config.new_settings(app_name, env, 'DEMO')
	step1 := base.with_default('host', '127.0.0.1')
	step2 := step1.with_default('port', '8080')
	step3 := step2.with_default('mode', env)
	step4 := step3.with_default('log_level', 'info')
	step5 := step4.with_default('db.path', 'data/demo.db')

	loaded, lerr := config.load_profile(step5, dir)
	if lerr != '' {
		exit_with(lerr, 1)
	}

	// 命令行覆盖：只有显式给过 flag 才落到 override 层
	mut final := loaded
	if fs.is_set('port') {
		port_arg := fs.get_int('port')
		final = final.set('port', '$port_arg')
	}
	if fs.get_string('log-level') != '' {
		final = final.set('log_level', fs.get_string('log-level'))
	}

	// 密钥：环境变量优先，其次密钥文件（首次生成）
	mut secret := os.getenv('DEMO_SESSION_SECRET')
	if secret == '' {
		os.mkdir_all(dir)
		secret_path := dir + '/' + app_name + '.secret'
		made, serr := config.load_or_create_secret(secret_path, 32)
		if serr != '' {
			exit_with(serr, 1)
		}
		secret = made
	}
	final = final.set('session_secret', secret)

	// prod 下要求密钥存在且够长
	verr := final.validate(['session_secret'])
	if verr != '' {
		exit_with('invalid config: ' + verr, 3)
	}

	println(final.summary())
	host := final.str('host')
	port := final.str('port')
	mode := final.str('mode')
	level := final.str('log_level')
	db := final.str('db.path')
	println('listen $host:$port mode=$mode log=$level db=$db')
}
