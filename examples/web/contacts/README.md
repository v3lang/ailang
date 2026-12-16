# Web 版通讯录（veb + tmpl + static + orm/SQLite）

一个能真跑的全栈小应用：页面路由、模板渲染、静态资源、SQLite 持久化、表单校验、
搜索与分页。它是 P5「Web 栈与全栈 MVP」第 5 项（SQLite 驱动 + ORM）的配套示例。

```text
examples/web/contacts/
├── v.mod                    # 项目根（让 app/ 作为模块被两个入口共用）
├── main.v                   # 入口：flag 解析 + 起服务
├── app/
│   ├── app.v                # 模型、迁移、种子数据、模板装载
│   ├── routes.v             # 路由装配与处理函数
│   ├── view.v               # 模板数据（json.Value）、分页、URL 编解码
│   └── messages.v           # 全部用户可见文案
├── selftest/
│   ├── main.v               # 脱网 E2E：起真服务走真 socket
│   └── main.out             # 金标输出
├── templates/               # layout / list / form
└── public/style.css
```

## 构建与运行

```powershell
# 仓库根
python vlib/compiler/vcc.py examples/web/contacts/main.v -o examples/web/contacts/contacts.exe
examples\web\contacts\contacts.exe -port 19500 -db contacts.db
```

浏览器打开 <http://127.0.0.1:19500/>。模板与静态资源按 **exe 所在目录**查找，
所以产物必须放在 `examples/web/contacts/` 下（也可以从任意目录启动）。

```bash
# Linux
vlib/compiler/vcc.sh examples/web/contacts/main.v -o examples/web/contacts/contacts
examples/web/contacts/contacts -port 19500 -db contacts.db
```

参数：

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-host` | `127.0.0.1` | 监听地址；本机拦回环时用 `0.0.0.0` |
| `-port` | `19500` | HTTP 端口 |
| `-db` | `contacts.db` | SQLite 文件；首次启动自动建表 |
| `-lib` | 空 | sqlite3 动态库路径；空则先找系统路径，再找 `third/sqlite3/sqlite3.dll` |
| `-seed` | `true` | 空库时写入 3 条示例联系人 |

## 路由

| 方法 | 路径 | 作用 |
| --- | --- | --- |
| GET | `/` | 列表 + `?q=` 搜索 + `?page=` 分页 |
| GET | `/contacts/new` | 新建表单 |
| POST | `/contacts` | 建一行，成功 302 回 `/`；姓名为空 422 回填表单 |
| GET | `/contacts/:id/edit` | 编辑表单（回填） |
| POST | `/contacts/:id` | 保存编辑，302 回 `/` |
| POST | `/contacts/:id/delete` | 删除，302 回 `/` |
| GET | `/healthz` | 探活，返回 `ok` |
| GET | `/static/*rest` | `public/` 下的静态资源（强 ETag、`..` 一律 404） |

## 端到端回归

```powershell
$env:V_SQLITE_DLL='D:\vlang\third\sqlite3\sqlite3.dll'   # 或系统 PATH 上有 sqlite3
$env:VLANG_TEST_HOST='192.168.1.128'                     # 本机拦回环时（服务端改绑 0.0.0.0）
python tests/run_web_example.py
```

脚本会构建 `selftest/main.v`、跑真实 socket 上的全部流程，与 `selftest/main.out`
逐行比对；找不到 sqlite3 时按 `SKIP:` 跳过。

## 几个实现要点

- **处理函数是闭包工厂**：`Store`（SQLite 句柄 + 模型 + 解析好的模板树）按值捕获，
  不用全局变量；返回值写裸函数类型 `fn (veb.Ctx) http.Response`。
- **闭包不碰模块级 `const`**：先落成本地变量再进捕获列表（本子集限制）。
- **值全部走绑定**：`insert/update` 只写 `Row` 里给了的列，所以 `DEFAULT` 生效，
  也能只改一列；`LIKE` 搜索的 `%`/`_`/`\` 先转义再配 `ESCAPE '\'`。
- **模板是纯数据驱动**：`tmpl` 不认识函数调用，分页链接、搜索词等都在 V 里算好。
- **不走 `@else`**：多行模板里改用两个独立的 `@if`，避免 `}` 与 `@else` 之间的
  空白被当成正文（本子集解析器的行为）。
- **URL 编解码自己写**：子集里没有 `url_encode/url_decode`，示例在 `app/view.v`
  提供了一份最小实现（按 UTF-8 字节做 `%XX`）。
