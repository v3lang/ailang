/* =====================================================================
 * V 0.0.1 (assembly edition) -- BSD platform runtime
 *   FreeBSD / OpenBSD / NetBSD x86_64 share the same syscall ABI here:
 *   rax=number, args rdi/rsi/rdx/r10/r8/r9, error is reported via CF.
 *   syscall numbers and open(2) flags follow the BSD ABI (not Linux).
 * ===================================================================== */
.equ SYS_READ,          3
.equ SYS_WRITE,         4
.equ SYS_OPEN,          5
.equ SYS_CLOSE,         6
.equ SYS_EXIT,          1
.equ OPEN_TRUNC_FLAGS,  1537  /* 0x601: O_WRONLY|O_CREAT|O_TRUNC */
.equ OPEN_APPEND_FLAGS, 521   /* 0x209: O_WRONLY|O_CREAT|O_APPEND */

.macro CHECK_ERR target
    jc \target
.endm

.include "rt_posix.inc"
