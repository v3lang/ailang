# 本地 w64devkit GCC（仅 Windows）

`vcc --release` 会优先寻找 clang/gcc。Windows 上没有系统 GCC 时，可以把这个
目录作为仓库内的本地工具链，驱动会自动识别，不需要改 PATH。

## 自动安装（推荐）

在仓库根目录执行：

```powershell
python scripts\setup_tools.py --gcc-only
python scripts\setup_tools.py --gcc-only --check
```

脚本会下载固定版本的 `py-win-x86-64-gcc==0.1.2` wheel，校验 SHA-256 后安装到
`third\pygcc`，再用包内的 `7zr.exe` 解压 `w64devkit-x64-2.7.0.7z.exe`。

## 手动安装

```powershell
python -m pip install --no-warn-script-location --target third\pygcc py-win-x86-64-gcc==0.1.2
$data = 'third\pygcc\py_win_x86_64_gcc\data_pack'
& "$data\7zr.exe" x "$data\w64devkit-x64-2.7.0.7z.exe" -o"$data" -y
```

解压后 GCC 位于：

```text
third\pygcc\py_win_x86_64_gcc\data_pack\w64devkit\bin\gcc.exe
```

已验证版本：GCC 15.2.0（w64devkit 2.7.0），C 后端 23/23，IR 专项 7/7，
C-only 专项 24/24。

## 使用

```powershell
.\vcc.ps1 examples\fib.v -Out bin\fib.exe -Release
```

驱动会把 `gcc.exe` 所在目录临时加入子进程 PATH，因此 `as.exe`/`ld.exe` 能被
正确找到。二进制工具链不纳入仓库，`.gitignore` 已排除 `third/pygcc/*`。
