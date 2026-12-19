# 部署

三种方式，按「能多简单就多简单」排：

1. **目录打包**（推荐先试）：`scripts/package.py` 出一个自带 exe、模板、静态资源、
   `sqlite3.dll` 的目录，拷到目标机器就能跑，不需要源码、Python 或编译器。
2. **Docker**：`deploy/Dockerfile` 多阶段构建，运行阶段只有 glibc + libsqlite3。
3. **systemd**：`deploy/vlang-board.service` 是打包目录的常驻模板。

## 1. 目录打包

```sh
python scripts/package.py --app board                     # Windows: TCC 调试产物
python scripts/package.py --app board --release --cc gcc   # 发布：gcc -O2
python scripts/package.py --app contacts
```

产物（`dist/`，已 gitignore）：

```
dist/board-win64/             dist/board-linux-x64/
  board.exe  |  board           templates/ public/ i18n/
  sqlite3.dll（Windows 才有）    run.cmd / run.sh  README.md  SHA256SUMS
dist/board-win64.zip  |  dist/board-linux-x64.tar.gz
```

可执行文件按「自己所在目录」找资源，所以整目录拷走即可：

```
run.cmd                       # Windows，监听 0.0.0.0:19600，数据在 data/board.db
PORT=8080 ./run.sh            # Linux
ADMIN_PASS=S3cret run.cmd     # 改管理员口令
```

`-db` 指向的父目录不存在时会先建出来（`open_db` 里做的，两个示例都有），所以
`board.exe -db data/board.db` 在空目录里也能直接起，不必先 `mkdir data`。

实测（Windows 11）：

| 应用 | 打包目录 | 其中 exe | 启动后 |
|---|---|---|---|
| board | 2,331,905 字节（含 1,619,856 字节 `sqlite3.dll`） | 693,248（gcc -O2） | `/healthz`=`ok`、`/`=302（未登录跳登录页）、`data/board.db` 40,960 字节 |
| contacts | 2,224,707 字节（含同一个 dll） | 595,456 | `/healthz`=`ok`、`/`=302、`data/contacts.db` 36,864 字节 |

同目录先删掉 `data/` 再直接起 exe（不走 `run.cmd`）也验证过：目录被自动创建、
库能建表，`/healthz` 照常 `ok`。全程没有源码、Python 与编译器参与。

实测（Linux，Ubuntu 22.04 / gcc 11.4 / python3.12，2 核 3 GB 云主机）：

```
python3 scripts/package.py --app board --release --cc gcc
# 10.7 s 完成，dist/board-linux-x64 499,699 字节 + dist/board-linux-x64.tar.gz
ldd dist/board-linux-x64/board
#   libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6
#   libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6
#   （sqlite3 不在 ldd 里：运行时 dlopen libsqlite3.so.0）
./run.sh    # /healthz=ok、/=302、data/board.db 40,960 字节
```

也就是说 Linux 那边是**一个 481,608 字节的 ELF + 模板/静态/i18n 目录**，只依赖
glibc 和目标机上的 `libsqlite3.so.0`（Debian/Ubuntu 的 `libsqlite3-0`），
源码和 Python 都不需要。


## 2. Docker

```sh
docker build -f deploy/Dockerfile -t vlang-board:0.6.0 .
docker run -d --name board -p 19600:19600 \
  -e ADMIN_PASS='换成自己的口令' -v "$PWD/data:/app/data" vlang-board:0.6.0
```

- 构建阶段 `debian:bookworm-slim` + `gcc libc6-dev python3`，跑
  `vcc.py examples/web/board/main.v --release --cc gcc`。
- 运行阶段只装 `libsqlite3-0` 与 `curl`（后者给 `HEALTHCHECK` 用）。
- `HEALTHCHECK` 打 `/healthz`；数据卷挂 `/app/data`。
- 上下文用 `.dockerignore` 剔掉 `.git`、`.cache`、`third/*` 与本机产物。

**未实测**：本机没有 Docker 守护进程，这一步只做了静态检查（见本节末的
"没验证的部分"），第一次在目标机 `docker build` 时请留意 gcc 版本与
`libsqlite3-0` 是否在源里。

## 3. systemd

```sh
sudo cp -r dist/board-linux-x64 /opt/vlang-board
sudo cp deploy/vlang-board.service /etc/systemd/system/
echo 'ADMIN_PASS=换成自己的口令' | sudo tee /etc/vlang-board.env
sudo chmod 600 /etc/vlang-board.env
sudo systemctl daemon-reload && sudo systemctl enable --now vlang-board
```

单元文件里只放端口与路径，口令走 `/etc/vlang-board.env`（`EnvironmentFile`），
因为单元文件对所有本地用户可读。

## 运行参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `-host` | `127.0.0.1` | 监听地址；打包脚本与容器都改成 `0.0.0.0` |
| `-port` | board 19600 / contacts 19500 | HTTP 端口 |
| `-db` | `board.db` / `contacts.db` | SQLite 文件 |
| `-lib` | 空 | sqlite3 库路径；空则按 `-lib` → `V_SQLITE_DLL` → `sqlite3.dll` → exe 同目录 → 仓库 `third/` → cwd 找 |
| `-seed` | `true` | 空库时灌示例数据；`-seed=false` 关掉 |
| `-admin-pass` | `admin12345` | 空用户库时建管理员，**生产必须改** |

## 运维要点

- **健康检查**：`GET /healthz` 返回 `text/plain` 的 `ok`，不需要认证。
- **数据**：唯一要持久化的是 `data/*.db`；SQLite 单文件，冷备直接拷（停服后拷或用
  sqlite3 的 `.backup`）。
- **日志**：进程往 stdout 打一行启动信息，请求日志由 `vlib/log` 由应用决定；容器里
  用 `docker logs`，systemd 用 `journalctl -u vlang-board`。
- **优雅停止**：当前版本没有信号处理，`kill` 即退出；SQLite 事务写入，不会留半个
  事务。要"先摘流量再停"就靠前面的反向代理或容器编排。
- **反向代理**：程序自己发 `nosniff`/`DENY`/`Referrer-Policy`/`CSP` 等安全头；
  TLS 还没有（`net.http` 无 TLS），需要 HTTPS 时在前面挂 nginx/caddy。
- **限流**：`vlib/ops` 的令牌桶在应用层接了 `/login` 等敏感路由，见 `board/README.md`。

## 没验证的部分（如实记录）

- Docker 镜像只写了 Dockerfile 与 `.dockerignore`，本机没有 Docker 守护进程，
  未做 `docker build` / `docker run`。
- systemd 单元只做了语法与路径检查，未在真实 systemd 主机上启过。
- Linux 的 `dist/board-linux-x64` 是**在 Linux 机器上跑 `scripts/package.py`** 产出的
  （Windows 上只能出 `board-win64`）；该目录**已实测启动过**，见上面的 Linux 一节。
- 打包脚本本身没进 CI：CI 只跑单元/回归测试，没有"打完包再跑一次"的门禁。

