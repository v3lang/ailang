#!/usr/bin/env python3
"""压测与 soak 的共用底座：编译应用、起服务、等健康检查、读内存。

`tests/bench_http.py`（并发压测）与 `tests/soak_http.py`（长跑）都从这里拿东西，
所以"怎么起一个真服务"只有一份实现。

约定：
- 服务绑 `0.0.0.0`，客户端连 `VLANG_TEST_HOST`（默认 `127.0.0.1`）。本机拦回环时
  设成局域网地址即可，和 `run_web_example.py` 用同一套环境变量。
- 二进制放在示例目录里（模板/静态资源相对 exe 解析），用完删掉；库文件用临时目录，
  不碰仓库里的 `data/`。
- 错误文案集中在下面的常量里，脚本里不写散串。
"""

from __future__ import annotations

import http.client
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VCC = ROOT / "vlib" / "compiler" / "vcc.py"
TCC = ROOT / "third" / "tcc" / "tcc.exe"

EXE_SUFFIX = ".exe" if os.name == "nt" else ""
TEST_HOST = os.environ.get("VLANG_TEST_HOST", "127.0.0.1")
BIND_HOST = "0.0.0.0"

APPS = {
    "board": {
        "src": ROOT / "examples" / "web" / "board" / "main.v",
        "port": 19600,
        "db": "board.db",
    },
    "contacts": {
        "src": ROOT / "examples" / "web" / "contacts" / "main.v",
        "port": 19500,
        "db": "contacts.db",
    },
}

MSGS = {
    "unknown_app": "unknown app {name} (known: {known})",
    "build_failed": "build failed: {why}",
    "not_ready": "service not ready within {sec}s ({why})",
    "port_busy": "port {port} is already in use; stop the old instance first",
    "no_lib": "sqlite3 library not found (set V_SQLITE_DLL or put sqlite3.dll in third/sqlite3/)",
}


def msg(key: str, **kw) -> str:
    return MSGS[key].format(**kw)


def port_free(port: int) -> bool:
    s = socket.socket()
    # 上一轮压测留下的 TIME_WAIT 套接字会挡住 bind；POSIX 上先开 SO_REUSEADDR，
    # 与服务端自己 bind 时的选项一致，才算"能不能起"。Windows 的 SO_REUSEADDR
    # 语义不同（会抢别人的端口），不能开。
    if os.name != "nt":
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", port))
        return True
    except OSError:
        return False
    finally:
        s.close()


def build(name: str, release: bool = False, cc: str | None = None) -> Path:
    app = APPS[name]
    out = app["src"].parent / ("bench_app" + EXE_SUFFIX)
    cmd = [sys.executable, str(VCC), str(app["src"]), "-o", str(out)]
    if release:
        cmd += ["--release"]
    if cc:
        cmd += ["--cc", cc]
    p = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(msg("build_failed", why=(p.stderr.strip() or p.stdout.strip())))
    return out


class Server:
    """起一个真服务；`with Server("board") as srv:` 结束后进程与临时库都清掉。"""

    def __init__(self, name: str, release: bool = False, cc: str | None = None,
                 port: int | None = None):
        if name not in APPS:
            raise SystemExit(msg("unknown_app", name=name, known=", ".join(APPS)))
        self.name = name
        self.app = APPS[name]
        self.port = port or self.app["port"]
        self.release = release
        self.cc = cc
        self.exe: Path | None = None
        self.proc: subprocess.Popen | None = None
        self._tmpdir: tempfile.TemporaryDirectory | None = None
        self._log = None
        self._log_path: Path | None = None

    @property
    def base(self) -> str:
        return f"http://{TEST_HOST}:{self.port}"

    def __enter__(self) -> "Server":
        return self.start()

    def __exit__(self, *exc) -> None:
        self.stop()

    def start(self) -> "Server":
        if not port_free(self.port):
            raise SystemExit(msg("port_busy", port=self.port))
        self.exe = build(self.name, self.release, self.cc)
        self._tmpdir = tempfile.TemporaryDirectory(prefix="vlang_load_")
        db_path = Path(self._tmpdir.name) / self.app["db"]
        self._log_path = Path(self._tmpdir.name) / "server.log"
        self._log = open(self._log_path, "w", encoding="utf-8", errors="replace")
        env = dict(os.environ)
        if TCC.is_file():
            env.setdefault("V_CC", str(TCC))
        self.proc = subprocess.Popen(
            [str(self.exe), "-host", BIND_HOST, "-port", str(self.port), "-db", str(db_path)],
            cwd=str(self.exe.parent), env=env,
            stdout=self._log, stderr=subprocess.STDOUT,
        )
        self._wait_ready()
        return self

    def _wait_ready(self, timeout: float = 30.0) -> None:
        deadline = time.time() + timeout
        last = ""
        while time.time() < deadline:
            if self.proc is not None and self.proc.poll() is not None:
                raise SystemExit(msg("not_ready", sec=int(timeout),
                                     why=self.tail_log() or f"exit {self.proc.returncode}"))
            try:
                status, _body, _hdr = get(self.port, "/healthz", timeout=2.0)
                if status == 200:
                    return
                last = f"status {status}"
            except OSError as exc:
                last = str(exc)
            time.sleep(0.1)
        raise SystemExit(msg("not_ready", sec=int(timeout), why=last))

    def rss(self) -> int | None:
        if self.proc is None:
            return None
        return rss_bytes(self.proc.pid)

    def tail_log(self, limit: int = 800) -> str:
        if self._log is not None:
            self._log.flush()
        if self._log_path is None or not self._log_path.is_file():
            return ""
        text = self._log_path.read_text(encoding="utf-8", errors="replace").strip()
        return text[-limit:]

    def stop(self) -> None:
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=5)
        if self._log is not None:
            self._log.close()
            self._log = None
        if self.exe is not None:
            try:
                self.exe.unlink()
            except OSError:
                pass
            self.exe = None
        if self._tmpdir is not None:
            self._tmpdir.cleanup()
            self._tmpdir = None


def get(port: int, path: str, timeout: float = 10.0,
        host: str | None = None) -> tuple[int, bytes, dict]:
    """一次 GET：返回 (status, body, headers)。用短连接，省得复用时序干扰延迟统计。"""
    conn = http.client.HTTPConnection(host or TEST_HOST, port, timeout=timeout)
    try:
        conn.request("GET", path, headers={"Connection": "close",
                                           "User-Agent": "vlang-load/1"})
        resp = conn.getresponse()
        body = resp.read()
        return resp.status, body, dict(resp.getheaders())
    finally:
        conn.close()


def rss_bytes(pid: int) -> int | None:
    """进程常驻内存（字节）。两个平台各一条系统调用，拿不到就返回 None。"""
    if os.name == "nt":
        return _rss_windows(pid)
    try:
        with open(f"/proc/{pid}/statm", "r", encoding="ascii") as fh:
            pages = int(fh.read().split()[1])
    except (OSError, IndexError, ValueError):
        return None
    return pages * os.sysconf("SC_PAGE_SIZE")


def _rss_windows(pid: int) -> int | None:
    import ctypes
    from ctypes import wintypes

    class ProcessMemoryCounters(ctypes.Structure):
        _fields_ = [
            ("cb", wintypes.DWORD),
            ("PageFaultCount", wintypes.DWORD),
            ("PeakWorkingSetSize", ctypes.c_size_t),
            ("WorkingSetSize", ctypes.c_size_t),
            ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
            ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
            ("PagefileUsage", ctypes.c_size_t),
            ("PeakPagefileUsage", ctypes.c_size_t),
        ]

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    psapi = ctypes.WinDLL("psapi", use_last_error=True)
    handle = kernel32.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return None
    try:
        counters = ProcessMemoryCounters()
        counters.cb = ctypes.sizeof(counters)
        if not psapi.GetProcessMemoryInfo(handle, ctypes.byref(counters), counters.cb):
            return None
        return int(counters.WorkingSetSize)
    finally:
        kernel32.CloseHandle(handle)


def percentile(sorted_values: list[float], pct: float) -> float:
    if not sorted_values:
        return 0.0
    idx = int(round((len(sorted_values) - 1) * pct / 100.0))
    return sorted_values[idx]


def latency_summary(samples_ms: list[float]) -> dict:
    s = sorted(samples_ms)
    if not s:
        return {"n": 0, "min": 0.0, "p50": 0.0, "p90": 0.0, "p99": 0.0, "max": 0.0, "avg": 0.0}
    return {
        "n": len(s),
        "min": s[0],
        "p50": percentile(s, 50),
        "p90": percentile(s, 90),
        "p99": percentile(s, 99),
        "max": s[-1],
        "avg": sum(s) / len(s),
    }


def human_bytes(n: int | None) -> str:
    if n is None:
        return "n/a"
    value = float(n)
    for unit in ("B", "KiB", "MiB", "GiB"):
        if value < 1024:
            return f"{value:.1f} {unit}"
        value /= 1024
    return f"{value:.1f} TiB"
