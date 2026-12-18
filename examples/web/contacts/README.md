# Web 版通讯录（veb + tmpl + static + orm/SQLite + auth）

一个能真跑的全栈小应用：**登录 / 会话 / CSRF**、页面路由、模板渲染、静态资源、
SQLite 持久化、表单校验、搜索与分页。它是 P5「Web 栈与全栈 MVP」第 5、6 项的配套
示例（第 5 项 SQLite + ORM，第 6 项认证/会话）。

```text
examples/web/contacts/
├── v.mod                    # 项目根（让 app/ 作为模块被两个入口共用）
├── main.v                   # 入口：flag 解析 + 起服务
├── app/
│   ├── app.v                # 模型、迁移、种子数据、模板装载
│   ├── auth.v               # 用户表、登录/退出、请求守卫（登录 + CSRF + 安全头）
│   ├── routes.v             # 路由装配与处理函数
│   ├── view.v               # 模板数据（json.Value）、分页、URL 编解码
│   └── messages.v           # 全部用户可见文案
├── selftest/
│   ├── main.v               # 脱网 E2E：起真服务走真 socket（含登录/CSRF/退出）
│   └── main.out             # 金标输出
├── templates/               # layout / list / form / login
└── public/style.css
```

## 构建与运行

```powershell
# 仓库根
python vlib/compiler/vcc.py examples/web/contacts/main.v -o examples/web/contacts/contacts.exe
examples\web\contacts\contacts.exe -port 19500 -db contacts.db -admin-pass 'change-me-now'
```

浏览器打开 <http://127.0.0.1:19500/>，会被跳到 `/login`；用 `admin` +
`-admin-pass` 的密码登录。模板与静态资源按 **exe 所在目录**查找，所以产物必须放在
`examples/web/contacts/` 下（也可以从任意目录启动）。

```bash
# Linux
vlib/compiler/vcc.sh examples/web/contacts/main.v -o examples/web/contacts/contacts
examples/web/contacts/contacts -port 19500 -db contacts.db -admin-pass 'change-me-now'
```

参数：

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-host` | `127.0.0.1` | 监听地址；本机拦回环时用 `0.0.0.0` |
| `-port` | `19500` | HTTP 端口 |
| `-db` | `contacts.db` | SQLite 文件；首次启动自动建表 |
| `-lib` | 空 | sqlite3 动态库路径；空则自动找（见下节） |
| `-seed` | `true` | 空库时写入 3 条示例联系人 |
| `-admin-pass` | `admin12345` | **仅在用户表为空时**生效；生产必须改，至少 8 位 |

## sqlite3 动态库

库是运行时加载的，编译不需要它；`third/sqlite3/sqlite3.dll` 不入库，新克隆的仓库里
没有这个文件。`-lib` 为空时按下面的顺序挑第一个能加载的：

1. 环境变量 `V_SQLITE_DLL`
2. `sqlite3.dll`（Windows 的 exe 目录与 PATH / Linux 的 `libsqlite3.so`）
3. exe 同目录的 `sqlite3.dll`
4. 从 exe 目录向上最多 6 层找到的仓库 `third/sqlite3/sqlite3.dll`
5. cwd 相对的 `third/sqlite3/sqlite3.dll`（从仓库根启动时）

所以从仓库根或 `examples/web/contacts/` 里启动都能跑；把 exe 拷到别处时，把
`sqlite3.dll` 放在它旁边即可。一个都找不到会打印

```
contacts: sqlite3 library not found (tried: ...); pass -lib <path> or set V_SQLITE_DLL
```

库找到了但数据库文件打不开（目录不存在、没权限）则打印
`contacts: cannot open database ...: <SQLite 自己的消息>`。

## 路由

| 方法 | 路径 | 登录 | 作用 |
| --- | --- | --- | --- |
| GET | `/login` | 否 | 登录表单 |
| POST | `/login` | 否 | 校验口令 → 建会话 → `Set-Cookie` → 302 `/`；失败 401 回填 |
| POST | `/logout` | 是 + CSRF | 销毁会话、清 cookie，302 `/login` |
| GET | `/` | 是 | 列表 + `?q=` 搜索 + `?page=` 分页 |
| GET | `/contacts/new` | 是 | 新建表单 |
| POST | `/contacts` | 是 + CSRF | 建一行，成功 302 回 `/`；姓名为空 422 回填表单 |
| GET | `/contacts/:id/edit` | 是 | 编辑表单（回填） |
| POST | `/contacts/:id` | 是 + CSRF | 保存编辑，302 回 `/` |
| POST | `/contacts/:id/delete` | 是 + CSRF | 删除，302 回 `/` |
| GET | `/healthz` | 否 | 探活，返回 `ok` |
| GET | `/static/*rest` | 否 | `public/` 下的静态资源（强 ETag、`..` 一律 404） |

未登录访问受保护路径 → 302 `/login`；缺少/错误 CSRF → 403。

## 端到端回归

```powershell
$env:V_SQLITE_DLL='D:\vlang\third\sqlite3\sqlite3.dll'   # 或系统 PATH 上有 sqlite3
$env:VLANG_TEST_HOST='192.168.1.128'                     # 本机拦回环时（服务端改绑 0.0.0.0）
python tests/run_web_example.py
```

脚本会构建 `selftest/main.v`、跑真实 socket 上的全部流程（未登录跳转、错误口令 401、
登录发 cookie、无 CSRF 403、带 CSRF 增删改查、退出后会话失效），与
`selftest/main.out` 逐行比对；找不到 sqlite3 时按 `SKIP:` 跳过。

## 安全设计（第 6 项）

- **口令哈希**：`vlib/auth` 的 `sha256$<iter>$<salt>$<hash>`，12k 轮摘要链 + 16 字节
  随机盐；校验按存库参数重算，格式不认识一律拒绝。不是严格 PBKDF2（见
  `vlib/auth/password.v` 顶部），换语言实现要照抄链式规则。
- **会话**：`auth_sessions` 表（`id/user/csrf/created_ms/expires_ms`），id 24 字节随机、
  8 小时 TTL；`find` 遇过期即删。存表而不是进程内 map，是因为闭包按值捕获、数组
  push 会与原件分家，而 SQLite 句柄拷贝共享同一连接（还能重启不丢会话）。
- **Cookie**：`HttpOnly; SameSite=Lax; Path=/`，HTTPS 下再加 `Secure`（示例传 false）。
- **CSRF**：令牌跟会话走，写操作必须带隐藏字段或 `X-CSRF-Token`，比较恒定工作量。
- **CORS**：`vlib/auth` 提供白名单 + 预检；本示例同源，未启用跨域。
- **安全头**：守卫给所有响应补 `nosniff` / `X-Frame-Options: DENY` /
  `Referrer-Policy` / `Permissions-Policy` / `CSP`（`default-src 'self'`，所以样式
  与脚本都在 `public/` 里，页面没有内联 style/script）。

## 几个实现要点

- **处理函数是闭包工厂**：`Store`（SQLite 句柄 + 模型 + 模板树 + 会话门面）按值捕获，
  不用全局变量；返回值写裸函数类型 `fn (veb.Ctx) http.Response`。
- **守卫是 struct 不是函数值**：`net.http.Handler` 是 interface（`handle(req)`），
  函数值实现不了 interface，所以 `app.Guard` 包一层。
- **本子集没有 `mut` 形参**：给响应补头的函数都是「进一个 Response、出一个 Response」
  （`auth.security_headers` / `auth.with_cookie` / `auth.apply_cors`）。
- **`Set-Cookie` 要追加不能替换**：`Response.set_header` 同名会覆盖，多条 cookie 走
  `auth.with_cookie`。
- **值全部走绑定**：`insert/update` 只写 `Row` 里给了的列，所以 `DEFAULT` 生效，
  也能只改一列；`LIKE` 搜索的 `%`/`_`/`\` 先转义再配 `ESCAPE '\'`。
- **模板是纯数据驱动**：`tmpl` 不认识函数调用，分页链接、CSRF 令牌、用户名都在 V 里
  算好塞进 JSON。
- **不走 `@else`**：多行模板里改用两个独立的 `@if`，避免 `}` 与 `@else` 之间的
  空白被当成正文（本子集解析器的行为）。
- **URL 编解码自己写**：子集里没有 `url_encode/url_decode`，示例在 `app/view.v`
  提供了一份最小实现（按 UTF-8 字节做 `%XX`）。
