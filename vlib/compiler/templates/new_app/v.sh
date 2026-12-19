#!/bin/sh
# __NAME__ 的本机便捷入口：等价于把参数交给 vcmd.py。
# 这里写死了生成时机器的 python 与 vlang 仓库路径，换机器请直接用
#   python <仓库>/vlib/compiler/vcmd.py run
exec "__PYTHON__" "__VCMD__" "$@"
