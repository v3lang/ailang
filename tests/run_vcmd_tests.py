#!/usr/bin/env python3
"""`v new` / `v run` / `v build` 的回归。

覆盖：脚手架文件齐全与占位替换、重名与非法名的退出码、非项目目录报错、
编译产物、`v run` 真实起服务并探活 `/healthz` 与 `/`、`-v`、以及
`vcc.py new` 的转发入口。

工作目录统一建在仓库的 `.build/vcmd_tests/`（已 gitignore），不往仓库外写文件。
本机拦回环时设置 `VLANG_TEST_HOST`（如 `192.168.1.128`），程序用 `-host 0.0.0.0` 起。

用法：
    python tests/run_vcmd_tests.py [-v]
"""

from __future__ import annotations

import http.client
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VCMD = ROOT / "vlib" / "compiler" / "vcmd.py"
VCC = ROOT / "vlib" / "compiler" / "vcc.py"
WORK = ROOT / ".build" / "vcmd_tests"
HOST = os.environ.get("VLANG_TEST_HOST", "127.0.0.1")
PORT = 19761
TIMEOUT = 90
IS_WINDOWS = os.name == "nt"
VERBOSE = "-v" in sys.argv


def log(text: str) -> None:
    if VERBOSE:
        print(text)


def run(args: list[str], cwd: Path) -> tuple[int, str, str]:
    p = subprocess.run([sys.executable] + args, cwd=str(cwd),
                       capture_output=True, text=True, timeout=TIMEOUT)
    log(f"  $ {' '.join(args)} -> {p.returncode}")
    if VERBOSE and p.stdout.strip():
        log("    out: " + p.stdout.strip().replace("\n", "\n         "))
    if VERBOSE and p.stderr.strip():
        log("    err: " + p.stderr.strip().replace("\n", "\n         "))
    return p.returncode, p.stdout, p.stderr


def wait_health(port: int, seconds: float = 40.0) -> tuple[bool, str]:
    deadline = time.time() + seconds
    last = ""
    while time.time() < deadline:
        try:
            conn = http.client.HTTPConnection(HOST, port, timeout=2)
            conn.request("GET", "/healthz")
            resp = conn.getresponse()
            body = resp.read().decode("utf-8", "replace")
            conn.close()
            if resp.status == 200:
                return True, body
            last = f"status {resp.status}"
        except OSError as exc:
            last = str(exc)
        time.sleep(0.3)
    return False, last


def http_get(port: int, path: str) -> tuple[int, str]:
    conn = http.client.HTTPConnection(HOST, port, timeout=5)
    conn.request("GET", path)
    resp = conn.getresponse()
    body = resp.read().decode("utf-8", "replace")
    conn.close()
    return resp.status, body


def start(cwd: Path, extra: list[str]) -> subprocess.Popen:
    kwargs: dict[str, object] = {}
    if IS_WINDOWS:
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    out = open(WORK / "run.out", "w", encoding="utf-8")
    return subprocess.Popen([sys.executable, str(VCMD), "run"] + extra,
                            cwd=str(cwd), stdout=out, stderr=subprocess.STDOUT,
                            **kwargs)


def stop(proc: subprocess.Popen) -> None:
    if proc.poll() is not None:
        return
    if IS_WINDOWS:
        subprocess.call(["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        try:
            os.killpg(os.getpgid(proc.pid), 15)
        except OSError:
            proc.terminate()
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()


def main() -> int:
    if WORK.exists():
        shutil.rmtree(WORK, ignore_errors=True)
    WORK.mkdir(parents=True)
    passed = failed = 0

    def check(name: str, ok: bool, detail: str = "") -> None:
        nonlocal passed, failed
        if ok:
            passed += 1
            print(f"ok   {name}")
        else:
            failed += 1
            print(f"FAIL {name}" + (f": {detail}" if detail else ""))

    print(f"host {HOST}")

    # 1. v new 生成项目
    rc, out, err = run([str(VCMD), "new", "helloapp"], WORK)
    project = WORK / "helloapp"
    names = sorted(p.name for p in project.iterdir()) if project.is_dir() else []
    want = sorted([".gitignore", "README.md", "main.v", "v.bat", "v.mod", "v.sh"])
    check("new creates project", rc == 0 and names == want, f"rc={rc} names={names} err={err}")
    vmod = (project / "v.mod").read_text(encoding="utf-8") if project.is_dir() else ""
    check("new fills v.mod name", "name: 'helloapp'" in vmod, vmod)
    main_v = (project / "main.v").read_text(encoding="utf-8") if project.is_dir() else ""
    check("new fills entry name", "__NAME__" not in main_v and "helloapp" in main_v)
    bat = (project / "v.bat").read_text(encoding="utf-8") if project.is_dir() else ""
    check("new fills wrapper", "__VCMD__" not in bat and "__PYTHON__" not in bat)

    # 2. 错误路径
    rc, _, err = run([str(VCMD), "new", "helloapp"], WORK)
    check("new rejects existing dir", rc == 2 and "已存在" in err, f"rc={rc} err={err}")
    rc, _, err = run([str(VCMD), "new", "1bad"], WORK)
    check("new rejects bad name", rc == 2 and "字母" in err, f"rc={rc} err={err}")
    rc, _, err = run([str(VCMD), "new"], WORK)
    check("new needs a name", rc == 2 and "需要一个项目名" in err, f"rc={rc} err={err}")
    empty = WORK / "empty"
    empty.mkdir()
    rc, _, err = run([str(VCMD), "run"], empty)
    check("run rejects non-project", rc == 2 and "v.mod" in err, f"rc={rc} err={err}")
    rc, out, _ = run([str(VCMD), "version"], WORK)
    check("version prints vlang", rc == 0 and out.startswith("vlang "), out)

    # 3. v build 产物
    rc, out, err = run([str(VCMD), "build"], project)
    exe = project / "bin" / ("helloapp.exe" if IS_WINDOWS else "helloapp")
    check("build writes bin/", rc == 0 and exe.is_file() and exe.stat().st_size > 0,
          f"rc={rc} err={err[-300:]}")

    # 4. v run：编译 + 起服务 + 探活
    proc = start(project, ["--", "-host", "0.0.0.0", "-port", str(PORT)])
    try:
        ok, body = wait_health(PORT)
        check("run serves /healthz", ok and body.strip() == "ok", f"{ok} {body!r}")
        if ok:
            status, page = http_get(PORT, "/")
            check("run serves /", status == 200 and "helloapp" in page, f"{status} {page[:80]!r}")
    finally:
        stop(proc)
    log("  run.out: " + (WORK / "run.out").read_text(encoding="utf-8", errors="replace"))

    # 5. v run -port 8080（没有 dir）时 -port 不能当目录，8080 也不能当目录：
    # 临时把入口移走，期望报“找不到入口 main.v”而不是“目录不存在: 8080”。
    entry = project / "main.v"
    hidden = project / "main.v.hidden"
    entry.rename(hidden)
    try:
        rc, _, err = run([str(VCMD), "run", "-port", str(PORT)], project)
        check("run forwards -port without dir",
              rc == 2 and "main.v" in err and "目录不存在" not in err,
              f"rc={rc} err={err[-200:]}")
    finally:
        hidden.rename(entry)

    # 6. vcc.py 转发
    rc, out, _ = run([str(VCC), "version"], WORK)
    check("vcc forwards version", rc == 0 and out.startswith("vlang "), out)
    rc, out, err = run([str(VCC), "new", "viavcc"], WORK)
    check("vcc forwards new", rc == 0 and (WORK / "viavcc" / "main.v").is_file(),
          f"rc={rc} err={err[-200:]}")

    print(f"{passed} passed, {failed} failed (v new / v run)")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
