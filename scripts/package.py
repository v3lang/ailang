#!/usr/bin/env python3
"""把 Web 示例打成可直接拷贝到目标机器运行的目录（外加压缩包）。

    python scripts/package.py --app board
    python scripts/package.py --app contacts --release --cc gcc

产物落在 `dist/<app>-<platform>/`：

    board(.exe)           可执行文件
    templates/ public/ i18n/   运行期资源（按示例实际有的拷）
    sqlite3.dll           Windows：仓库 third/sqlite3 里有就一起带
    run.cmd / run.sh      启动脚本（数据目录、端口、透传其余参数）
    README.md             这份包的部署说明
    SHA256SUMS            包内文件的校验和

紧邻一个 `dist/<app>-<platform>.zip`（Windows）或 `.tar.gz`（POSIX）。

可执行文件里的资源路径都是「exe 所在目录」，所以这个目录整体拷贝即可运行，
不需要源码，也不需要 Python。
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VCC = ROOT / "vlib" / "compiler" / "vcc.py"
WORK = ROOT / ".build" / "package"
DIST = ROOT / "dist"
SQLITE_DLL = ROOT / "third" / "sqlite3" / "sqlite3.dll"
IS_WINDOWS = os.name == "nt"

APPS = {
    "board": {
        "entry": "examples/web/board/main.v",
        "dirs": ["templates", "public", "i18n"],
        "port": 19600,
        "db": "board.db",
        "title": "vlang-board 论坛",
    },
    "contacts": {
        "entry": "examples/web/contacts/main.v",
        "dirs": ["templates", "public"],
        "port": 19500,
        "db": "contacts.db",
        "title": "vlang 通讯录",
    },
}


def platform_tag() -> str:
    return "win64" if IS_WINDOWS else "linux-x64"


def run_cmd(args: list[str]) -> None:
    print("+", " ".join(args))
    code = subprocess.call(args, cwd=str(ROOT))
    if code != 0:
        raise SystemExit(f"command failed ({code}): {' '.join(args)}")


def build(app: str, cfg: dict, release: bool, cc: str | None) -> Path:
    WORK.mkdir(parents=True, exist_ok=True)
    exe = WORK / (app + (".exe" if IS_WINDOWS else ""))
    if exe.exists():
        exe.unlink()
    args = [sys.executable, str(VCC), str(ROOT / cfg["entry"]), "-o", str(exe)]
    if release:
        args.append("--release")
    if cc:
        args += ["--cc", cc]
    run_cmd(args)
    return exe


def copy_tree(src: Path, dst: Path) -> None:
    if src.is_dir():
        shutil.copytree(src, dst)


def write_text(path: Path, text: str, crlf: bool = False) -> None:
    newline = "\r\n" if crlf else "\n"
    with open(path, "w", encoding="utf-8", newline=newline) as handle:
        handle.write(text)


def run_cmd_script(app: str, cfg: dict, exe_name: str) -> str:
    return f"""@echo off
rem {cfg['title']} 启动脚本：数据放 data\\，端口默认 {cfg['port']}。
rem 其余参数原样追加，例如 -admin-pass 改成自己的口令。
setlocal
set "APP=%~dp0"
if not exist "%APP%data" mkdir "%APP%data"
rem 生产环境请设置 ADMIN_PASS 或传 -admin-pass <口令>，别用示例默认值。
if "%ADMIN_PASS%"=="" goto run
"%APP%{exe_name}" -host 0.0.0.0 -port {cfg['port']} -db "%APP%data\\{cfg['db']}" -admin-pass "%ADMIN_PASS%" %*
goto :eof
:run
"%APP%{exe_name}" -host 0.0.0.0 -port {cfg['port']} -db "%APP%data\\{cfg['db']}" %*
"""


def run_sh_script(app: str, cfg: dict, exe_name: str) -> str:
    return f"""#!/bin/sh
# {cfg['title']} 启动脚本：数据放 data/，端口取 $PORT（默认 {cfg['port']}）。
# 其余参数原样追加，例如 -admin-pass 改成自己的口令。
set -e
dir=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$dir/data"
exec "$dir/{exe_name}" -host "${{HOST:-0.0.0.0}}" -port "${{PORT:-{cfg['port']}}}" \\
  -db "$dir/data/{cfg['db']}" "$@"
"""


def readme(app: str, cfg: dict, exe_name: str) -> str:
    return f"""# {cfg['title']}（打包目录）

这个目录不依赖源码、Python 或编译器：可执行文件按「自己所在目录」找
`templates/`、`public/`、`i18n/`（有的话）和 `sqlite3.dll`（Windows）。

## 运行

```
run.cmd                       # Windows
./run.sh                      # Linux / macOS
PORT=8080 ./run.sh            # 换端口（POSIX）
run.cmd -admin-pass S3cret    # 改管理员口令（其余参数原样透传）
```

打开 `http://<机器地址>:{cfg['port']}/`，健康检查 `GET /healthz` 返回 `ok`。

## 数据与日志

- 数据库：`data/{cfg['db']}`（首次启动自动建表；`-seed` 默认开启会灌示例数据，
  不想灌就传 `-seed=false`）。
- 目录 `data/` 是唯一需要持久化的东西，备份它就是备份全部业务数据。
- 启动脚本用 `-host 0.0.0.0`，所以局域网/公网可直接访问；只给本机用就改成
  `-host 127.0.0.1`。

## 停止

前台进程直接 Ctrl-C；后台用 `kill <pid>`。SQLite 是事务写入的，杀掉进程不会
留下半个事务，但建议先摘掉流量再停。当前版本没有信号处理，不做优雅等待。

## 参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `-host` | 127.0.0.1 | 监听地址 |
| `-port` | {cfg['port']} | HTTP 端口 |
| `-db` | {cfg['db']} | SQLite 文件路径 |
| `-lib` | 空 | sqlite3 库路径，空则自动找（见下） |
| `-admin-pass` | admin12345 | 空用户库时创建的管理员口令，**生产必须改** |

## sqlite3 库

Windows 包内已带 `sqlite3.dll`。Linux 用系统的 `libsqlite3.so.0`
（Debian/Ubuntu：`apt-get install -y libsqlite3-0`）；也可 `-lib /path/libsqlite3.so.0`
或设 `V_SQLITE_DLL`。库找不到时会打印试过的候选，不会伪装成"数据库打不开"。
"""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_sums(root: Path) -> None:
    lines = []
    for path in sorted(root.rglob("*")):
        if path.is_file() and path.name != "SHA256SUMS":
            rel = path.relative_to(root).as_posix()
            lines.append(f"{sha256_file(path)}  {rel}")
    write_text(root / "SHA256SUMS", "\n".join(lines) + "\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="package",
                                     description="package a vlang web example for deployment")
    parser.add_argument("--app", choices=sorted(APPS), required=True)
    parser.add_argument("--release", action="store_true", help="optimize with gcc/clang -O2")
    parser.add_argument("--cc", choices=("auto", "tcc", "gcc", "clang"),
                        help="force a C compiler")
    parser.add_argument("--no-archive", action="store_true", help="skip the zip/tar.gz")
    args = parser.parse_args(argv)

    app = args.app
    cfg = APPS[app]
    tag = platform_tag()
    name = f"{app}-{tag}"
    out = DIST / name
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)

    exe = build(app, cfg, args.release, args.cc)
    exe_name = exe.name
    shutil.copy2(exe, out / exe_name)

    for rel in cfg["dirs"]:
        copy_tree(ROOT / "examples" / "web" / app / rel, out / rel)

    if IS_WINDOWS and SQLITE_DLL.is_file():
        shutil.copy2(SQLITE_DLL, out / "sqlite3.dll")

    if IS_WINDOWS:
        write_text(out / "run.cmd", run_cmd_script(app, cfg, exe_name), crlf=True)
    write_text(out / "run.sh", run_sh_script(app, cfg, exe_name))
    if not IS_WINDOWS:
        (out / "run.sh").chmod(0o755)

    write_text(out / "README.md", readme(app, cfg, exe_name))
    write_sums(out)

    archive = ""
    if not args.no_archive:
        base = DIST / name
        if IS_WINDOWS:
            archive = shutil.make_archive(str(base), "zip", root_dir=str(DIST),
                                          base_dir=name)
        else:
            archive = shutil.make_archive(str(base), "gztar", root_dir=str(DIST),
                                          base_dir=name)

    total = sum(p.stat().st_size for p in out.rglob("*") if p.is_file())
    print(f"packaged: {out} ({total} bytes)")
    if archive:
        print(f"archive:  {archive}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
