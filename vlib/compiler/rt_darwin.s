/* =====================================================================
 * V 0.0.1 (assembly edition) -- macOS x86_64 platform runtime (experimental)
 *   Darwin syscalls use class 0x2000000 (unix): number = 0x2000000+n.
 *   ABI: rax=number, args rdi/rsi/rdx/r10/r8/r9, error is reported via CF.
 *   Apple does not guarantee syscall-number stability across releases.
 * ===================================================================== */
.equ SYS_READ,          0x2000003
.equ SYS_WRITE,         0x2000004
.equ SYS_OPEN,          0x2000005
.equ SYS_CLOSE,         0x2000006
.equ SYS_EXIT,          0x2000001
.equ OPEN_TRUNC_FLAGS,  1537  /* 0x601: O_WRONLY|O_CREAT|O_TRUNC */
.equ OPEN_APPEND_FLAGS, 521   /* 0x209: O_WRONLY|O_CREAT|O_APPEND */

.macro CHECK_ERR target
    jc \target
.endm

.include "rt_posix.inc"
