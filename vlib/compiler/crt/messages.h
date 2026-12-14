/* =====================================================================
 * C/TCC runtime diagnostic catalog.
 *
 * This is the ONLY file that should contain the C runtime's user-facing
 * error strings.  funcs.c and generated C reference the VMSG_* names;
 * translating a runtime means editing this file only.
 * ===================================================================== */
#ifndef VLANG_CRT_MESSAGES_H
#define VLANG_CRT_MESSAGES_H

#define VMSG_OOM                 "out of memory"
#define VMSG_DIV_ZERO            "division by zero"
#define VMSG_TYPE_MISMATCH       "type mismatch"
#define VMSG_PUSH_NON_ARRAY      "push on non-array"
#define VMSG_SORT_NON_ARRAY      "sort on non-array"
#define VMSG_ASSIGN_NON_MAP      "assign on non-map"
#define VMSG_INDEX_NON_MAP       "index on non-map"
#define VMSG_SLICE_BOUNDS        "slice bounds out of range"
#define VMSG_SLICE_NON_ARRAY     "slice on non-array"
#define VMSG_INDEX_BOUNDS        "array index out of bounds"
#define VMSG_INDEX_NON_ARRAY     "index on non-array"
#define VMSG_FORIN_UNSUPPORTED   "for-in on unsupported value"
#define VMSG_ASSERT_FAILED       "assert failed"
#define VMSG_PANIC               "panic"
#define VMSG_PANIC_EMPTY         "(no message)"
#define VMSG_PANIC_AT            "  at %s\n"
#define VMSG_PANIC_FRAME         "  frame %d: %p\n"
#define VMSG_OPT_MISSING_RETURN  "missing return in optional function"
#define VMSG_IFACE_DISPATCH      "interface method dispatched on unsupported value"
#define VMSG_THREAD_FAILED       "cannot start thread"
#define VMSG_MUTEX_FAILED        "cannot initialise mutex"
#define VMSG_COND_FAILED         "cannot initialise condition variable"
#define VMSG_NET_INIT            "cannot initialise sockets"
#define VMSG_NET_SOCKET          "cannot create socket"
#define VMSG_NET_BIND            "cannot bind socket"
#define VMSG_NET_LISTEN          "cannot listen on socket"
#define VMSG_NET_ACCEPT          "cannot accept connection"
#define VMSG_NET_CONNECT         "cannot connect socket"
#define VMSG_NET_RESOLVE         "cannot resolve host name"
#define VMSG_NET_SEND            "cannot send on socket"
#define VMSG_NET_RECV            "cannot receive from socket"
#define VMSG_NET_CLOSED          "socket is closed"
#define VMSG_CHAN_CLOSED         "send on closed channel"
#define VMSG_CHAN_CAPACITY       "channel capacity must be positive"
#define VMSG_SQLITE_OPEN         "cannot open sqlite database"
#define VMSG_SQLITE_LINK         "sqlite library is missing the needed entry points"
#define VMSG_SQLITE_PREPARE      "cannot prepare sqlite statement"
#define VMSG_SQLITE_STEP         "sqlite step failed"

#endif /* VLANG_CRT_MESSAGES_H */
