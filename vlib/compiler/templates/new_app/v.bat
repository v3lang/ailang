@echo off
rem __NAME__ 的本机便捷入口：等价于把参数交给 vcmd.py。
rem 注意：这里写死了生成时机器的 python 与 vlang 仓库路径，换机器请直接用
rem   python <仓库>\vlib\compiler\vcmd.py run
"__PYTHON__" "__VCMD__" %*
