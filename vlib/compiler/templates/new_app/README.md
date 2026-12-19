# __NAME__

`v new` 生成的最小 vlang Web 项目：`veb` 路由 + `flag` 参数 + 一个 `/healthz` 探针。

## 运行

```
v.bat run                 # Windows
./v.sh run                # Linux / macOS
```

等价写法（在任意目录）：

```
python <vlang 仓库>/vlib/compiler/vcmd.py run <本目录>
```

然后打开 <http://127.0.0.1:3000/>，`/healthz` 返回 `ok`。

本机拦回环（Windows 容器/防火墙）时改用局域网地址：

```
v.bat run -- -host 0.0.0.0 -port 3000
```

`--` 之后全部原样传给程序，所以 `-port` / `-host` 是应用自己的参数。

## 构建

```
v.bat build               # -> bin/__NAME__.exe
v.bat build --release     # 有 gcc/clang 时用 -O2
```

## 目录

```
v.mod        项目名（模块查找靠它认定项目根）
main.v       入口：路由、/healthz、flag
v.bat/v.sh   本机便捷包装（写死了当前机器的 python 与 vcmd.py 路径）
.build/      v run 的产物目录（已 gitignore）
```

`v.bat` / `v.sh` 只是省打字：换机器后直接用
`python <仓库>/vlib/compiler/vcmd.py run` 即可。
