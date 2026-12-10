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
#define VMSG_OPT_MISSING_RETURN  "missing return in optional function"
#define VMSG_IFACE_DISPATCH      "interface method dispatched on unsupported value"
#define VMSG_THREAD_FAILED       "cannot start thread"
#define VMSG_MUTEX_FAILED        "cannot initialise mutex"
#define VMSG_COND_FAILED         "cannot initialise condition variable"

#endif /* VLANG_CRT_MESSAGES_H */
