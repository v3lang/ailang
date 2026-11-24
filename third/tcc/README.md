# TinyCC（本地工具链，不入库）

`vcc` 会优先使用 `third\tcc\tcc.exe`（Linux 为 `third/tcc/tcc`）。该目录只放
本机 TinyCC，不提交二进制。

## 自动安装（推荐）

在仓库根目录执行：

```powershell
python scripts\setup_tools.py --tcc-only
python scripts\setup_tools.py --tcc-only --check
```

Linux：

```sh
python3 scripts/setup_tools.py --tcc-only
python3 scripts/setup_tools.py --tcc-only --check
```

脚本会下载固定版本的 Windows 0.9.27 win64 包，或在 Linux 上从源码构建
TinyCC 0.9.27。默认安装到 `third/tcc`，可用 `--prefix` 改目录。

## 手动安装

Windows 0.9.27 win64 的官方来源：

```text
https://download.savannah.gnu.org/releases/tinycc/tcc-0.9.27-win64-bin.zip
```

解压后目录应包含：

```text
third/tcc/tcc.exe
third/tcc/include/
third/tcc/lib/
third/tcc/libtcc.dll
```

Linux 从 `tcc-0.9.27.tar.bz2` 构建后，`make install` 默认把可执行文件放到
`<prefix>/bin/tcc`；`scripts/setup_tools.py` 会在 `third/tcc/tcc` 生成一个转调
`../bin/tcc` 的 wrapper，方便 `vcc` 直接识别。

## 验证

```powershell
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\tests\run_tcc_tests.ps1
# 23 passed, 0 failed
```

TinyCC 0.9.27 在 Windows x64 上对“结构体经 `...` 传递”支持不完整；`vtcc.py`
已把 `println/print/eprintln` 改成传 `Value[]` 数组，避免该 ABI 缺口。

TinyCC 采用 LGPL 2.1；本仓库不重新分发其二进制，请从上述官方地址获取。
