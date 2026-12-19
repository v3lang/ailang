"""User-visible text for `vcmd.py` (`v new` / `v run` / `v build`).

Error messages are not hardcoded in the logic (project convention): every
string here is a template, `fill()` substitutes `{name}` style fields.
"""

USAGE = """v — vlang 项目入口

  v new <name>                     在当前目录生成一个可运行的项目
  v run [dir] [--release] [--cc tcc|gcc|clang] [-- 应用参数...]
                                   编译到 <dir>/.build/ 并运行
  v build [dir] [-o out] [--release] [--cc ...]
                                   编译到 <dir>/bin/（或 -o 指定位置）
  v version                        打印版本

dir 缺省为当前目录；脚本会向上找 v.mod，找不到但有 main.v 的就地当项目根。
"""

ERRS = {
    "no_name": "v new 需要一个项目名：v new <name>",
    "too_many_args": "v new 只接受一个项目名，多余的参数：{extra}",
    "bad_name": "项目名只能由字母、数字、下划线组成，且不能以数字开头：{name}",
    "exists": "目录已存在，换一个名字或先删掉它：{path}",
    "no_such_dir": "目录不存在：{path}",
    "no_project": "这里既没有 v.mod 也没有 main.v，先 v new 一个项目：{path}",
    "no_entry": "项目里找不到入口文件 main.v：{path}",
    "no_value": "{opt} 需要一个值",
    "unknown_opt": "不认识的选项：{opt}（应用参数请写在 -- 之后）",
    "unknown_cmd": "不认识的子命令：{cmd}（v new / v run / v build / v version）",
    "cc_bad": "--cc 只接受 auto / tcc / gcc / clang：{value}",
    "exe_busy": "旧的产物删不掉，程序可能还在运行，先停掉它：{path}",
    "build_failed": "编译失败（退出码 {code}）",
}

OK_NEW = """v: 项目已生成 {path}

下一步：
  cd {name}
  v run              # 或 python <仓库>/vlib/compiler/vcmd.py run
  浏览器打开 http://127.0.0.1:3000/
"""

OK_BUILD = "built: {path}"


def fill(tpl: str, **fields: object) -> str:
    """Substitute `{name}` placeholders without failing on literal braces."""
    out = tpl
    for key, value in fields.items():
        out = out.replace("{" + key + "}", str(value))
    return out
