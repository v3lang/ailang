# config 示例：三层配置 + 密钥文件

一个「启动时把配置装配好」的样板：默认值在代码里，环境差异在 `.env`，临时调整
走命令行，密钥单独放。

## 目录

```
examples/config/
├── main.v
├── config/
│   ├── demo.env          # 所有环境共享的底稿
│   ├── demo.dev.env      # dev 覆盖（端口错开、日志放开）
│   └── demo.prod.env     # prod 覆盖（监听 0.0.0.0、日志收紧）
└── README.md
```

`config/demo.secret` 不在仓库里：首次运行自动生成 32 字节（64 个 hex 字符），
之后原样读回。`.gitignore` 已经把 `*.secret` 排除。

## 优先级

从高到低：**命令行 flag > 环境变量 `DEMO_*` > `.env` 文件 > 代码里的默认值**。

键到环境变量的映射：`db.path` → `DEMO_DB_PATH`（点、横线都变下划线，整体大写）。
环境变量读成空串视为「没设置」，所以故意留空要用 `set` 而不是 `export X=`。

## 构建与运行

```powershell
# 仓库根执行
python vlib/compiler/vcc.py examples/config/main.v -o examples/config/config-demo.exe
cd examples/config

.\config-demo.exe                       # dev：端口 9090（来自 demo.dev.env）
.\config-demo.exe -port 7070            # 命令行覆盖
.\config-demo.exe -env prod             # 0.0.0.0:8080（来自 demo.prod.env）
$env:DEMO_PORT=5555; .\config-demo.exe  # 环境变量压过文件
```

`-config-dir` 指错目录会直接报错退出（`config: config directory not found`），
不会静默退回默认值 —— 配置目录写错却照常启动，比起不来更危险。

## 代码里怎么接

```v
base := config.new_settings('demo', env, 'DEMO')
step := base.with_default('port', '8080')
step2 := step.with_default('host', '127.0.0.1')
s, err := config.load_profile(step2, 'config')    // 底稿 + <env> 覆盖
if err != '' { /* 退出 */ }
if fs.is_set('port') { s = s.set('port', '$port_arg') }
err2 := s.validate(['session_secret'])            // prod 下要求密钥 >= 32 字符
println(s.summary())                              // 敏感键自动脱敏
```

`Settings` 是只读快照：`with_default` / `set` / `load_file` 都返回新对象，所以
可以放心把快照传给别的函数，它不会被偷偷改掉。

## 注意

- 密钥永远不进 `.env`：配置文件会进仓库、进镜像、进聊天记录。
- `gen_secret` 依赖 `crypto.rand` 的系统随机源；两条源都拿不到时它会退回时钟混合，
  那种值只能区分实例，不能当签名密钥。上线前在同一台机器上连跑两次确认不同。
- 真正的敏感值不要打印：用 `config.redact(s, key)` 或直接 `s.summary()`。
