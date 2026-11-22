# TinyCC（本地工具链，不入库）

`vlib/compiler/vcc_tcc.ps1` 会优先使用 `third\tcc\tcc.exe`。该目录只放本机
TinyCC，不提交二进制。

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

验证：

```powershell
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\tests\run_tcc_tests.ps1
# 23 passed, 0 failed
```

TinyCC 0.9.27 在 Windows x64 上对“结构体经 `...` 传递”支持不完整；`vtcc.py`
已把 `println/print/eprintln` 改成传 `Value[]` 数组，避免该 ABI 缺口。

TinyCC 采用 LGPL 2.1；本仓库不重新分发其二进制，请从上述官方地址获取。
