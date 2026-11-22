/* =====================================================================
 * V 0.0.1 (assembly edition) -- shared constants
 * Target: x86-64 Linux, freestanding (no libc), GAS Intel syntax
 * ===================================================================== */

/* ---- token kinds ---- */
.equ TK_EOF,   0
.equ TK_ID,    1
.equ TK_INT,   2
.equ TK_STR,   3
.equ TK_PUNCT, 4
.equ TK_KW,    5

/* ---- keyword ids ---- */
.equ KWFN,    1
.equ KWIF,    2
.equ KWELSE,  3
.equ KWFOR,   4
.equ KWRET,   5
.equ KWMUT,   6
.equ KWTRUE,  7
.equ KWFALSE, 8
.equ KWBREAK, 9
.equ KWCONT,  10

/* ---- multi-character punctuation (single chars keep their ASCII code) ---- */
.equ P_DECL,  300      /* := */
.equ P_EQ,    301      /* == */
.equ P_NE,    302      /* != */
.equ P_LE,    303      /* <= */
.equ P_GE,    304      /* >= */
.equ P_AND,   305      /* && */
.equ P_OR,    306      /* || */
.equ P_INC,   307      /* ++ */
.equ P_DEC,   308      /* -- */

/* ---- AST node kinds ---- */
.equ N_INT,     1
.equ N_STR,     2
.equ N_BOOL,    3
.equ N_VAR,     4
.equ N_BIN,     5
.equ N_UN,      6
.equ N_CALL,    7
.equ N_LEN,     8
.equ N_ASSIGN,  9
.equ N_EXPR,    10
.equ N_VARDECL, 11
.equ N_IF,      12
.equ N_BLOCK,   13
.equ N_FOR,     14
.equ N_RETURN,  15
.equ N_BREAK,   16
.equ N_CONT,    17
.equ N_LIST,    18
.equ N_INDEX,    21
.equ N_INC,     19
.equ N_EMPTY,   20
.equ N_NIL,     22
.equ N_ARRAY,   23
.equ N_FIELD,   24
.equ N_STRUCT,  25
.equ N_FINIT,   26
.equ N_SET,     27
.equ N_PUSH,    28
.equ N_FLOAT,   29
.equ N_ZERO,    30

/* ---- arrays / structs ---- */
.equ VT_ARR,      3
.equ VT_OBJ_BASE, 100
.equ ARRHDR,      24       /* len, cap, data */
.equ ARRELSZ,     16       /* tag, payload */
.equ STRUCTSZ,    576
.equ STRUCTMAX,   64
.equ FIELDMAX,    16
.equ FIELDSZ,     32       /* name, len, offset, type */
.equ KWS_STRUCT,  11

/* ---- layout ---- */
.equ TOKSZ,       24
.equ TOKMAX,      8192
.equ NODESZ,      40
.equ NODEMAX,     16384
.equ FNSZ,        160       /* name, len, nparams, body, params[8]{ptr,len} */
.equ FUNCMAX,     128
.equ FRAME_SLOTS, 96
.equ FRAME_HDR,   16        /* parent, count */
.equ SLOTSZ,      40        /* name, len, tag, data, mut */
.equ FRAMESZ,     3856      /* FRAME_HDR + 96*40 = 3856 (16-byte aligned) */
.equ TOKBYTES,   196608    /* TOKMAX * TOKSZ */
.equ NODEBYTES,  655360    /* NODEMAX * NODESZ */
.equ FNBYTES,    20480     /* FUNCMAX * FNSZ */
.equ HEAPSZ,      33554432  /* 32 MiB bump allocator */

/* ---- value tags ---- */
.equ VT_INT,    0
.equ VT_STR,    1
.equ VT_BOOL,   2
.equ VT_I8,     10
.equ VT_I16,    11
.equ VT_I32,    12
.equ VT_I64,    13
.equ VT_U8,     14
.equ VT_U16,    15
.equ VT_U32,    16
.equ VT_U64,    17
.equ VT_F32,    18
.equ VT_F64,    19
.equ VT_NUM_END,20

/* ---- exec status ---- */
.equ ST_OK,     0
.equ ST_BREAK,  1
.equ ST_CONT,   2
.equ ST_RET,    3

.equ KW_COUNT, 11
