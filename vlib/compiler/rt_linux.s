/* =====================================================================
 * V 0.0.1 (assembly edition) -- Linux x86_64 platform runtime
 *   SysV syscall ABI: rax=number, args rdi/rsi/rdx/r10/r8/r9.
 *   Linux returns a negative errno in rax, so CHECK_ERR uses `js`.
 * ===================================================================== */
.equ SYS_READ,          0
.equ SYS_WRITE,         1
.equ SYS_OPEN,          2
.equ SYS_CLOSE,         3
.equ SYS_EXIT,          60
.equ OPEN_TRUNC_FLAGS,  577   /* O_WRONLY|O_CREAT|O_TRUNC */
.equ OPEN_APPEND_FLAGS, 1089  /* O_WRONLY|O_CREAT|O_APPEND */

.macro CHECK_ERR target
    test rax, rax
    js \target
.endm

.include "rt_posix.inc"
