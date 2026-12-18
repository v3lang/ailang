# vlang-board — 参考应用（P5 第九项）

一个小型论坛：注册、登录、发文、评论、分页、搜索、中英双语、管理页。它把 P5
里攒下的每个模块都用上了，一套代码同时服务两个入口：

| 模块 | 在这里的用处 |
| --- | --- |
| `veb` | 路由（`:id` 参数、`POST` 表单、404/405） |
| `tmpl` | 七个页面模板，`@if`/`@for`/布局 `@content` |
| `static` | `/static/*` 静态资源（ETag、类型、目录穿越防护） |
| `orm` + `sqlite` | 三张表、迁移、`search_page` 分页搜索 |
| `auth` | 口令哈希、会话表、CSRF、安全头 |
| `i18n` | 一份 CSV 并排装中英文案 |

```
examples/web/board/
├── main.v              入口：flag 解析 + 起服务
├── selftest/main.v     脱网 E2E（同一套路由，走真 socket）
├── selftest/main.out   上一次 E2E 的完整输出（对拍用）
├── app/                应用本体（模块 `app`，直接放在示例目录下）
│   ├── app.v           模型、迁移、种子、模板与文案装载、Store
│   ├── users.v         注册、登录、会话守卫、角色与内容级权限
│   ├── posts.v         文章与评论的处理器
│   ├── admin.v         管理页
│   ├── routes.v        路由装配（顺序有意义：`/posts/new` 在 `/posts/:id` 前）
│   ├── view.v          模板数据、分页、URL 编解码、正文摘要
│   ├── lang.v          语言协商、文案注入、时间戳格式化
│   └── messages.v      面向开发者/日志的文案
├── i18n/messages.csv   key,zh,en 三列，一行一句话
├── templates/          layout / list / post / editor / login / register / admin
└── public/style.css    暖色主题 + `prefers-color-scheme: dark`
```

## 构建与运行

```powershell
# 仓库根执行；默认 C/TCC 后端
python vlib/compiler/vcc.py examples/web/board/main.v -o examples/web/board/board.exe

# 起服务（模板、文案、静态资源都在 exe 旁边）
examples\web\board\board.exe -port 19600 -db board.db
```

浏览器打开 <http://127.0.0.1:19600/>，用 `-admin-pass`（默认 `admin12345`）登录
`admin`。本机拦回环时加 `-host 0.0.0.0`，用局域网 IP 访问。

flag：`-host` `-port` `-db` `-lib`（sqlite3 动态库路径）`-seed`（空库灌示例内容）
`-admin-pass`（空用户库时创建管理员的密码）。

## sqlite3 动态库

库是运行时加载的，编译不需要它；`third/sqlite3/sqlite3.dll` 不入库，新克隆的仓库里
没有这个文件。`-lib` 为空时按下面的顺序挑第一个能加载的：

1. 环境变量 `V_SQLITE_DLL`
2. `sqlite3.dll`（Windows 的 exe 目录与 PATH / Linux 的 `libsqlite3.so`）
3. exe 同目录的 `sqlite3.dll`
4. 从 exe 目录向上最多 6 层找到的仓库 `third/sqlite3/sqlite3.dll`
5. cwd 相对的 `third/sqlite3/sqlite3.dll`（从仓库根启动时）

所以从仓库根或 `examples/web/board/` 里启动都能跑；把 exe 拷到别处时，把
`sqlite3.dll` 放在它旁边即可。一个都找不到会打印

```
board: sqlite3 library not found (tried: ...); pass -lib <path> or set V_SQLITE_DLL
```

库找到了但数据库文件打不开（目录不存在、没权限）则打印
`board: cannot open database ...: <SQLite 自己的消息>`。

## 路由

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/` | 列表，支持 `?q=` 搜索与 `?page=` 分页 |
| GET | `/posts/new` | 发帖表单（登录后） |
| POST | `/posts` | 建帖 → 302 到详情 |
| GET | `/posts/:id` | 详情 + 评论 + 评论框 |
| GET | `/posts/:id/edit` | 编辑表单（作者或管理员） |
| POST | `/posts/:id` | 保存（作者或管理员） |
| POST | `/posts/:id/delete` | 删帖并级联删评论（作者或管理员） |
| POST | `/posts/:id/comments` | 发评论（登录即可） |
| POST | `/comments/:id/delete` | 删评论（评论作者或管理员） |
| GET | `/register` `POST /register` | 注册，成功后直接登录 |
| GET | `/login` `POST /login` | 登录（错误口令 401） |
| POST | `/logout` | 退出 |
| GET | `/admin` | 管理页（管理员，否则 403） |
| GET | `/healthz` | 探活，不碰数据库 |
| GET | `/static/*rest` | 静态资源 |

## 数据模型

| 表 | 列 |
| --- | --- |
| `users` | `id` `name`（唯一）`hash` `role`（`admin`/`user`，默认 `user`）`created_ms` |
| `posts` | `id` `title`（必填）`body` `author` `created_ms` `updated_ms` |
| `comments` | `id` `post_id` `author` `body`（必填）`created_ms` |

本子集没有反射也没有外键，所以：列声明是显式的（`orm.Model`）；删帖时由
`posts.v` 先删该帖评论再删帖（`orm` 不给级联）。

## 权限

- 未登录访问任何页面 → 302 `/login`；`/login`、`/register`、`/static/*`、
  `/healthz` 免登录。
- 所有 `POST` 必须带 CSRF 令牌（表单里的 `_csrf` 或 `X-CSRF-Token` 头），
  否则 403；登录/注册是例外（那时还没有会话）。
- 文章与评论用同一套内容级权限：`admin` 能动任何内容，普通用户只能动自己的
  （`app.can_touch`）。删别人的东西是 403，不是静默失败。
- 管理页只认 `role = admin`。

## 多语言

`i18n/messages.csv` 第一列是 key，后面每列一种语言（表头写语言名）：

```csv
key,zh,en
list_search,搜索,Search
```

- 加一种语言：CSV 里加一列，再把 locale 加进 `app.supported_langs()`。
- 漏翻的格子由 `i18n.missing()` 列出来；启动时若不为空会打一行告警
  （`board: N empty cell(s) in i18n CSV`），`selftest` 里断言它是 0。
- 模板不认函数调用，所以当前页要显示的文案在 `view.v` 里先算成 `L` 对象
  （键名与 CSV 的 key 一一对应，见 `lang.v` 的 `label_keys()`）。
- 选语言的顺序：`?lang=` > cookie `vlang_lang` > `Accept-Language` > `zh`。
  手选语言会写一年期的 cookie，翻页时保持。

## 已知限制（都是本子集的语言/运行时边界，不是疏忽）

- **模板只做点路径取值**（`@C.L.nav_home` 可以，函数调用不行），所以文案与布尔判断
  都在 `view.v` 里先算好：页面数据里带互补字段（`has_user`/`is_anon`、
  `has_comments`/`has_no_comments`），模板里只用正条件，避免把 else 分支写进视图。
  模板本身支持 `@if ... @else if ... @else` 与 `@if !x`（`}` 与 `@else` 之间允许空格
  或换行，2026-12-18 修），这里只是选择更平的写法。
- **语言切换不保留页码**：`lang_url` 只带 `q`，切语言回第一页（换语言后页码
  意义已经不同）。
- 时间戳按 **UTC** 显示（`stamp_text`），本子集的 `time` 没有时区库。
- 评论不分页：一篇文章的评论一次取完（示例数据量小；生产要加 `LIMIT/OFFSET`）。

## 脱网 E2E

```powershell
python vlib/compiler/vcc.py examples/web/board/selftest/main.v -o examples/web/board/selftest.exe
examples\web\board\selftest.exe            # 本机拦回环时先设 VLANG_TEST_HOST
```

它起真服务、走真 socket，覆盖：健康检查/静态资源/目录穿越、未登录跳转、
错误口令 401、登录、首页文案与 CSRF 长度、英文与中文搜索、语言切换、
详情页、无令牌 403、发帖、评论、编辑回填与保存、422 校验、管理页（200/403）、
注册与重名/弱口令、越权删除 403、删自己的评论与文章、404/400、管理员删除
（含级联）、退出后会话失效、优雅停止。输出与 `selftest/main.out` 逐行对拍。
