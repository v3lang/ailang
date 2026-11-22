# 本地 w64devkit GCC（仅 Windows）

`vcc --release` 会优先寻找 clang/gcc。Windows 上没有系统 GCC 时，可以把这个
目录作为仓库内的本地工具链，驱动会自动识别，不需要改 PATH。

## 获取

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
C-only 专项 23/23。

## 使用

```powershell
.\vcc.ps1 examples\fib.v -Out bin\fib.exe -Release
```

驱动会把 `gcc.exe` 所在目录临时加入子进程 PATH，因此 `as.exe`/`ld.exe` 能被
正确找到。二进制工具链不纳入仓库，`.gitignore` 已排除 `third/pygcc/*`。
