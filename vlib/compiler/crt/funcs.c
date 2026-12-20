#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <stdint.h>
#include <time.h>

#include <sys/types.h>
#include <sys/stat.h>

#ifdef _WIN32
#include <direct.h>
#include <io.h>
#define V_STAT_ISDIR(m) (((m) & _S_IFMT) == _S_IFDIR)
#else
#include <dirent.h>
#include <unistd.h>
#define V_STAT_ISDIR(m) S_ISDIR(m)
#endif

#include "messages.h"

typedef struct Value {
    long long tag;
    union { long long i; double f; void *p; } u;
} Value;

typedef struct Arr {
    long long len;
    long long cap;
    Value *data;
} Arr;

typedef struct MapEntry {
    Value key;
    Value val;
    int used;
} MapEntry;

typedef struct Map {
    long long len;
    long long cap;
    MapEntry *entries;
    long long default_tag;
} Map;

typedef struct Opt {
    int ok;
    Value val;
    const char *err;
} Opt;

typedef Value (*VFnPtr)(Value, Value *, long long);

typedef struct VFn {
    VFnPtr fn;
    Value recv;
} VFn;

static long long g_argc;
static char **g_argv;
static const char *g_source_path;

static void v_die(const char *what) {
    fprintf(stderr, "vlang: %s\n", what);
    exit(2);
}

static void v_assert_fail(const char *msg) {
    if (msg && msg[0]) {
        fprintf(stderr, "vlang: %s: %s\n", VMSG_ASSERT_FAILED, msg);
    } else {
        fprintf(stderr, "vlang: %s\n", VMSG_ASSERT_FAILED);
    }
    exit(2);
}

/* Panic prints the message and the function the compiler says it came from,
 * then exits with status 2 (same code as a failed assert). Setting
 * VLANG_PANIC_TRACE=1 additionally dumps a few raw return addresses; they are
 * not symbolised, so the default stays quiet and byte-stable for tests. */
static void v_panic(Value msg, const char *where) {
    const char *text = msg.u.p ? (const char *)msg.u.p : NULL;
    fprintf(stderr, "vlang: %s: %s\n", VMSG_PANIC,
            (text && text[0]) ? text : VMSG_PANIC_EMPTY);
    if (where && where[0]) {
        fprintf(stderr, VMSG_PANIC_AT, where);
    }
    if (getenv("VLANG_PANIC_TRACE")) {
#if defined(__GNUC__) && !defined(__TINYC__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wframe-address"
        fprintf(stderr, VMSG_PANIC_FRAME, 0, __builtin_return_address(0));
        fprintf(stderr, VMSG_PANIC_FRAME, 1, __builtin_return_address(1));
        fprintf(stderr, VMSG_PANIC_FRAME, 2, __builtin_return_address(2));
#pragma GCC diagnostic pop
#else
        fprintf(stderr, "  (no frame dump: this C compiler cannot read return addresses)\n");
#endif
    }
    exit(2);
}

/* --------------------------------------------------------------- allocator
 * Every runtime allocation goes through these hooks. The default backend is
 * the host allocator; a compile run can switch to the arena below so a whole
 * lexer/parser pass is released in one go instead of per object. */
typedef struct VAllocator {
    void *(*alloc)(long long size);
    void *(*zalloc)(long long size);
    void *(*realloc)(void *ptr, long long size);
    void (*free)(void *ptr);
} VAllocator;

static long long g_alloc_calls;
static long long g_alloc_bytes;

static void *v_sys_alloc(long long size) {
    void *p;
    p = malloc((size_t)(size > 0 ? size : 1));
    return p;
}

static void *v_sys_zalloc(long long size) {
    void *p;
    p = calloc(1, (size_t)(size > 0 ? size : 1));
    return p;
}

static void *v_sys_realloc(void *ptr, long long size) {
    void *p;
    p = realloc(ptr, (size_t)(size > 0 ? size : 1));
    return p;
}

static void v_sys_free(void *ptr) {
    free(ptr);
}

static VAllocator v_sys_allocator = {
    v_sys_alloc, v_sys_zalloc, v_sys_realloc, v_sys_free
};

/* Arena blocks are bump allocated; free is a no-op and every block stores its
 * own size so realloc can copy the old bytes. */
typedef struct VArenaBlock {
    struct VArenaBlock *next;
    long long cap;
    long long used;
} VArenaBlock;

static VArenaBlock *g_arena_blocks;
static long long g_arena_block_size = 1 << 16;
static long long g_arena_used;
/* 作用域结束后把空块挂到这条链上给下一个作用域复用：请求级 arena 每请求都要
 * 一块 64 KiB，反复 malloc/free 会让堆一直长（实测 /login 每请求 +62 KiB，
 * 就是因为一次请求里有两个作用域轮流要新块）。留几块够周转即可。 */
static VArenaBlock *g_arena_spare;
static long long g_arena_spare_count;
static long long g_arena_new_blocks;
#define V_ARENA_SPARE_MAX 8

/* 0 表示 arena 没有打开；否则是打开它的线程 id。作用域 arena 是**线程自有**的：
 * 别的线程进来分配时仍然走系统分配器，而不是往这个线程的 bump 块里塞——
 * 否则请求作用域一收，工作线程手里的指针就成了悬垂指针。 */
static long long g_arena_owner;

static long long v_thread_id(void);

static int v_ptr_in_arena(void *ptr) {
    VArenaBlock *b = g_arena_blocks;
    char *p = (char *)ptr;
    while (b) {
        char *lo = (char *)(b + 1);
        char *hi = lo + b->cap;
        if (p >= lo && p < hi) return 1;
        b = b->next;
    }
    return 0;
}

static int v_arena_mine(void) {
    return g_arena_owner != 0 && g_arena_owner == v_thread_id();
}

static void *v_arena_alloc(long long size) {
    long long need = (size + 8 + 7) & ~7LL;
    VArenaBlock *b = g_arena_blocks;
    char *home;
    if (!b || b->used + need > b->cap) {
        long long cap = need > g_arena_block_size ? need : g_arena_block_size;
        VArenaBlock *nb = g_arena_spare;
        if (nb && nb->cap >= need) {
            g_arena_spare = nb->next;
            g_arena_spare_count--;
            nb->used = 0;
        } else {
            nb = (VArenaBlock *)malloc(sizeof(VArenaBlock) + (size_t)cap + 16);
            if (!nb) return NULL;
            g_arena_new_blocks++;
            nb->cap = cap;
            nb->used = 0;
        }
        nb->next = g_arena_blocks;
        g_arena_blocks = nb;
        b = nb;
    }
    home = (char *)(b + 1) + b->used;
    b->used += need;
    g_arena_used += need;
    *(long long *)home = size;
    return home + 8;
}

static void *v_arena_zalloc(long long size) {
    void *p = v_arena_alloc(size);
    if (p) memset(p, 0, (size_t)size);
    return p;
}

static void *v_arena_realloc(void *ptr, long long size) {
    long long old;
    void *out;
    if (!ptr) return v_arena_alloc(size);
    old = *((long long *)ptr - 1);
    out = v_arena_alloc(size);
    if (!out) return NULL;
    if (old > 0) memcpy(out, ptr, (size_t)(old < size ? old : size));
    return out;
}

static VAllocator *g_alloc = &v_sys_allocator;

/* 诊断计数器：区分「走 arena」与「走系统堆」的分配，用来查请求级常驻增长。 */
static long long g_sys_calls;
static long long g_sys_bytes;

static void *v_alloc(long long size) {
    void *p;
    if (v_arena_mine()) {
        p = v_arena_alloc(size);
    } else {
        p = g_alloc->alloc(size);
        g_sys_calls++;
        g_sys_bytes += size;
    }
    g_alloc_calls++;
    g_alloc_bytes += size;
    if (!p) v_die(VMSG_OOM);
    return p;
}

static void *v_zalloc(long long size) {
    void *p;
    if (v_arena_mine()) {
        p = v_arena_zalloc(size);
    } else {
        p = g_alloc->zalloc(size);
        g_sys_calls++;
        g_sys_bytes += size;
    }
    g_alloc_calls++;
    g_alloc_bytes += size;
    if (!p) v_die(VMSG_OOM);
    return p;
}

/* realloc 要看指针是不是本线程 arena 里发的：是就在 arena 里搬，不是就走系统
 * realloc（作用域外分配的对象被请求内改动时，它就留在系统堆上，不会跟着
 * scope_end 一起消失）。 */
static void *v_realloc(void *ptr, long long size) {
    void *p;
    /* realloc(NULL, n) 就是 malloc(n)：生成码里「空串/空数组先长成缓冲」走的正是
     * 这条路，若把它丢给系统堆，整条倍增链（128→256→…→4096）都会留在堆上，
     * 每请求泄漏十几 KiB（实测 /login 每请求 +60 KiB 的主因）。 */
    if (!ptr && v_arena_mine()) {
        p = v_arena_alloc(size);
    } else if (ptr && v_arena_mine() && v_ptr_in_arena(ptr)) {
        p = v_arena_realloc(ptr, size);
    } else {
        p = g_alloc->realloc(ptr, size);
        g_sys_calls++;
        g_sys_bytes += size;
    }
    g_alloc_calls++;
    g_alloc_bytes += size;
    if (!p) v_die(VMSG_OOM);
    return p;
}

static void v_free(void *ptr) {
    if (!ptr) return;
    /* arena 指针不收（作用域结束整块放掉）；系统指针照常 free，哪怕当前就在
     * 作用域里——请求里释放启动期分配的对象是合法的。 */
    if (g_arena_owner != 0 && v_ptr_in_arena(ptr)) return;
    g_alloc->free(ptr);
}

/* Arena lifetime is the whole compile run: everything allocated after
 * v_arena_on() is released by v_arena_off(). */
static void v_arena_on(long long block) {
    if (block > 0) g_arena_block_size = block;
    g_arena_owner = v_thread_id();
}

static void v_arena_off(void) {
    VArenaBlock *b = g_arena_blocks;
    g_arena_owner = 0;
    while (b) {
        VArenaBlock *next = b->next;
        free(b);
        b = next;
    }
    g_arena_blocks = NULL;
    g_arena_used = 0;
    /* 待用块不解散：请求级 arena 是「每请求 on/off」，若在这里一并 free，就变成
     * 每请求一次 64 KiB malloc/free，Windows 堆不会把页面还给系统，RSS 一直涨
     * （实测 /login +62 KiB/请求）。这些块由 v_arena_pool_release() 统一回收。 */
}

/* 进程收尾时把待用块还回去；长驻服务不需要调用，块会一直复用。保留为外部符号
 * 是为了让生成的 C 在 -Wall 下不报「定义未使用」。 */
void v_arena_pool_release(void) {
    while (g_arena_spare) {
        VArenaBlock *n = g_arena_spare->next;
        free(g_arena_spare);
        g_arena_spare = n;
    }
    g_arena_spare_count = 0;
}

static long long v_arena_bytes(void) {
    return g_arena_used;
}

long long v_arena_new_blocks(void) {
    return g_arena_new_blocks;
}

long long v_sys_calls(void) {
    return g_sys_calls;
}

long long v_sys_bytes(void) {
    return g_sys_bytes;
}

/* Resident set size in bytes: 让监管与 soak 直接在进程内读 RSS，省得外部抓 pid。
 * POSIX 读 /proc/self/statm；Windows 下不链 psapi（TCC 的导入库没有
 * K32GetProcessMemoryInfo），返回 0，由外部用 ctypes 采 WorkingSet
 * （tests/loadlib.py 就是这么做的）。 */
long long v_rss_bytes(void) {
#ifdef _WIN32
    return 0;
#else
    FILE *f = fopen("/proc/self/statm", "r");
    long long total = 0, resident = 0;
    long long page = (long long)sysconf(_SC_PAGESIZE);
    if (!f) return 0;
    if (fscanf(f, "%lld %lld", &total, &resident) != 2) resident = 0;
    fclose(f);
    return resident * page;
#endif
}

/* Scoped arenas: a request handler opens one, everything it allocates lands in
 * the bump blocks, and closing it walks the block list back to the snapshot.
 * Nesting is LIFO, which is all a request loop needs; blocks allocated between
 * two snapshots belong to the inner scope. */
typedef struct VArenaScope {
    VArenaBlock *block;
    long long used;
    long long live;
    long long owned;
    struct VArenaScope *prev;
} VArenaScope;

static VArenaScope *g_arena_scopes;

static long long v_arena_live(void) {
    long long total = 0;
    VArenaBlock *b = g_arena_blocks;
    while (b) { total += b->used; b = b->next; }
    return total;
}

static long long v_arena_depth(void) {
    long long d = 0;
    VArenaScope *s = g_arena_scopes;
    while (s) { d++; s = s->prev; }
    return d;
}

static long long v_arena_scope_begin(long long block) {
    VArenaScope *s = (VArenaScope *)malloc(sizeof(VArenaScope));
    if (!s) v_die(VMSG_OOM);
    s->block = g_arena_blocks;
    s->used = g_arena_blocks ? g_arena_blocks->used : 0;
    s->live = v_arena_live();
    s->owned = g_arena_owner == 0 ? 1 : 0;
    s->prev = g_arena_scopes;
    g_arena_scopes = s;
    if (s->owned) {
        if (block > 0) g_arena_block_size = block;
        g_arena_owner = v_thread_id();
    }
    return s->live;
}

static long long v_arena_scope_end(void) {
    VArenaScope *s = g_arena_scopes;
    long long freed;
    long long owned;
    long long before;
    if (!s) return 0;
    before = v_arena_live();
    g_arena_scopes = s->prev;
    while (g_arena_blocks != s->block) {
        VArenaBlock *n = g_arena_blocks->next;
        if (g_arena_spare_count < V_ARENA_SPARE_MAX && g_arena_blocks->cap >= g_arena_block_size) {
            /* 挂到待用链上，省掉每请求一次 malloc/free 的堆抖动。 */
            g_arena_blocks->used = 0;
            g_arena_blocks->next = g_arena_spare;
            g_arena_spare = g_arena_blocks;
            g_arena_spare_count++;
        } else {
            free(g_arena_blocks);
        }
        g_arena_blocks = n;
    }
    if (g_arena_blocks) g_arena_blocks->used = s->used;
    freed = before - v_arena_live();
    owned = s->owned;
    free(s);
    /* The scope that switched the arena on switches it off again; an arena the
     * program opened itself stays until it calls drop. */
    if (owned) v_arena_off();
    return freed < 0 ? 0 : freed;
}

static long long v_alloc_calls(void) {
    return g_alloc_calls;
}

static long long v_alloc_bytes(void) {
    return g_alloc_bytes;
}

static Value v_void(void) {
    Value v;
    v.tag = -1;
    v.u.i = 0;
    return v;
}

static Value v_int(long long x) {
    Value v;
    v.tag = 0;
    v.u.i = x;
    return v;
}

static Value v_bool(int x) {
    Value v;
    v.tag = 2;
    v.u.i = x ? 1 : 0;
    return v;
}

static Value v_str(const char *s) {
    Value v;
    v.tag = 1;
    v.u.p = (void *)s;
    return v;
}

static Value v_obj(long long tag, void *p) {
    Value v;
    v.tag = tag;
    v.u.p = p;
    return v;
}

/* Raw pointers live behind their own tag (22) so they never alias a function
 * value (tag 20). Only `unsafe` code in the language can create or read one;
 * these helpers are the shims that vlib/runtime wraps. */
static Value v_ptr(void *p) {
    Value v;
    v.tag = 22;
    v.u.p = p;
    return v;
}

/* The `void *` signatures are deliberate: `fn C.v_ptr_*` in vlib/runtime maps
 * `voidptr` to `void*`, so the shims must match the generated prototypes. */
static long long v_ptr_load(void *p, long long offset) {
    return *(long long *)((char *)p + offset);
}

static void v_ptr_store(void *p, long long offset, long long value) {
    *(long long *)((char *)p + offset) = value;
}

static long long v_ptr_load_u8(void *p, long long offset) {
    return (long long)((unsigned char *)p)[offset];
}

static void v_ptr_store_u8(void *p, long long offset, long long value) {
    ((unsigned char *)p)[offset] = (unsigned char)value;
}

static void v_mem_copy(void *dst, void *src, long long n) {
    if (n > 0) memcpy(dst, src, (size_t)n);
}

static void *v_str_ptr(const char *s) {
    return (void *)s;
}

static Value v_fn_new(VFnPtr fn, Value recv) {
    VFn *f = (VFn *)v_alloc(sizeof(VFn));
    if (!f) v_die(VMSG_OOM);
    f->fn = fn;
    f->recv = recv;
    return v_obj(20, f);
}

static Value v_fn_call(Value fn, Value *args, long long argc) {
    VFn *f = (VFn *)fn.u.p;
    if (!f || !f->fn) return v_void();
    return f->fn(f->recv, args, argc);
}

/* Zero value of a function type: a callable handle with no target. */
static Value v_fn_zero(void) {
    return v_obj(20, NULL);
}

/* Capture environment for a closure: the captured values in declaration order.
 * Tag 21 keeps it out of ordinary array printing and copying helpers. */
static Value v_clo_env(Value *caps, long long n) {
    Arr *a = (Arr *)v_alloc(sizeof(Arr));
    if (!a) v_die(VMSG_OOM);
    a->len = n;
    a->cap = n;
    a->data = (Value *)v_alloc(sizeof(Value) * (size_t)(n > 0 ? n : 1));
    if (!a->data) v_die(VMSG_OOM);
    for (long long i = 0; i < n; i++) a->data[i] = caps[i];
    return v_obj(21, a);
}

static Value v_error(Value msg) {
    Value v;
    v.tag = 6;
    v.u.p = msg.u.p;
    return v;
}

static Value v_opt_ok(Value val) {
    Opt *o = (Opt *)v_alloc(sizeof(Opt));
    if (!o) v_die(VMSG_OOM);
    o->ok = 1;
    o->val = val;
    o->err = NULL;
    return v_obj(5, o);
}

static Value v_opt_err(Value err) {
    Opt *o = (Opt *)v_alloc(sizeof(Opt));
    if (!o) v_die(VMSG_OOM);
    o->ok = 0;
    o->val = v_void();
    o->err = (const char *)err.u.p;
    return v_obj(5, o);
}

static int v_opt_ok_p(Value v) {
    return v.tag == 5 && v.u.p && ((Opt *)v.u.p)->ok;
}

static Value v_opt_is_some(Value v) {
    return v_bool(v_opt_ok_p(v));
}

static Value v_opt_is_none(Value v) {
    return v_bool(!v_opt_ok_p(v));
}

static Value v_float_tag(double x, long long tag) {
    Value v;
    v.tag = tag;
    v.u.f = x;
    return v;
}

static Value v_float(double x) {
    return v_float_tag(x, 19);
}

#define T_ENUM_BASE 200

static Value v_enum(long long tag, long long x) {
    Value v;
    v.tag = tag;
    v.u.i = x;
    return v;
}

static long long v_to_i(Value v) {
    if (v.tag == 18 || v.tag == 19) return (long long)v.u.f;
    if (v.tag == 1) return atoll((const char *)v.u.p);
    return v.u.i;
}

static double v_to_d(Value v) {
    if (v.tag == 18 || v.tag == 19) return v.u.f;
    return (double)v.u.i;
}

static int v_truth(Value v) {
    if (v.tag == 1) return ((const char *)v.u.p)[0] != 0;
    if (v.tag == 18 || v.tag == 19) return v.u.f != 0.0;
    return v.u.i != 0;
}

/* Calls a callable handed over as a raw bit pattern, with no arguments, and
 * reports whether it returned a truthy value. The FFI only marshals scalars, so
 * a function value crosses as the VFn pointer it carries (tag 20). Used by
 * vlib/task workers, which receive job handles through a Chan.
 *
 * Kept free of other helper names on purpose: the runtime trimmer decides
 * reachability by scanning source text, so mentioning a helper in a comment
 * would drag its whole block into every program. */
static long long v_fn_bits_call0(long long bits) {
    Value fn;
    fn.tag = 20;
    memset(&fn.u, 0, sizeof(fn.u));
    fn.u.p = (void *)(size_t)bits;
    return v_truth(v_fn_call(fn, NULL, 0)) ? 1 : 0;
}

static char *v_strdup_len(const char *s, long long n) {
    char *p = (char *)v_alloc((size_t)n + 1);
    if (!p) v_die(VMSG_OOM);
    if (n) memcpy(p, s, (size_t)n);
    p[n] = 0;
    return p;
}

static char *v_strdup(const char *s) {
    return v_strdup_len(s, (long long)strlen(s));
}

static Value v_arr_new(void);
static Value v_arr_pushv(Value arr, Value item);

static const char *v_str_text(Value v) {
    return (const char *)v.u.p;
}

static Value v_str_contains(Value s, Value sub) {
    return v_bool(strstr(v_str_text(s), v_str_text(sub)) != NULL);
}

static Value v_str_starts_with(Value s, Value pre) {
    const char *x = v_str_text(s);
    const char *y = v_str_text(pre);
    return v_bool(strncmp(x, y, strlen(y)) == 0);
}

static Value v_str_ends_with(Value s, Value suf) {
    const char *x = v_str_text(s);
    const char *y = v_str_text(suf);
    size_t nx = strlen(x), ny = strlen(y);
    return v_bool(ny <= nx && strcmp(x + nx - ny, y) == 0);
}

static Value v_str_to_upper(Value s) {
    const char *x = v_str_text(s);
    char *p = v_strdup(x);
    char *q;
    for (q = p; *q; q++) {
        if (*q >= 'a' && *q <= 'z') *q = (char)(*q - 'a' + 'A');
    }
    return v_str(p);
}

static Value v_str_to_lower(Value s) {
    const char *x = v_str_text(s);
    char *p = v_strdup(x);
    char *q;
    for (q = p; *q; q++) {
        if (*q >= 'A' && *q <= 'Z') *q = (char)(*q - 'A' + 'a');
    }
    return v_str(p);
}

static int v_str_space(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

static Value v_str_trim_space(Value s) {
    const char *x = v_str_text(s);
    size_t start = 0, end = strlen(x);
    while (start < end && v_str_space(x[start])) start++;
    while (end > start && v_str_space(x[end - 1])) end--;
    return v_str(v_strdup_len(x + start, (long long)(end - start)));
}

static Value v_str_replace(Value s, Value old, Value rep) {
    const char *x = v_str_text(s);
    const char *a = v_str_text(old);
    const char *b = v_str_text(rep);
    size_t nx = strlen(x), na = strlen(a), nb = strlen(b);
    size_t count = 0, i, pos = 0, out_len;
    char *out, *p;
    if (na == 0) return v_str(v_strdup(x));
    for (i = 0; i + na <= nx; ) {
        if (strncmp(x + i, a, na) == 0) {
            count++;
            i += na;
        } else {
            i++;
        }
    }
    out_len = count * nb + (nx - count * na);
    out = (char *)v_alloc(out_len + 1);
    if (!out) v_die(VMSG_OOM);
    p = out;
    i = 0;
    while (i < nx) {
        if (i + na <= nx && strncmp(x + i, a, na) == 0) {
            memcpy(p, b, nb);
            p += nb;
            i += na;
        } else {
            *p++ = x[i++];
        }
    }
    *p = '\0';
    return v_str(out);
}

static Value v_str_repeat(Value s, Value n) {
    const char *x = v_str_text(s);
    long long times = v_to_i(n);
    size_t nx = strlen(x), i;
    char *out, *p;
    if (times <= 0) return v_str("");
    out = (char *)v_alloc(nx * (size_t)times + 1);
    if (!out) v_die(VMSG_OOM);
    p = out;
    for (i = 0; i < (size_t)times; i++) {
        memcpy(p, x, nx);
        p += nx;
    }
    *p = '\0';
    return v_str(out);
}

static Value v_str_split(Value s, Value sep) {
    const char *x = v_str_text(s);
    const char *d = v_str_text(sep);
    size_t nx = strlen(x), nd = strlen(d);
    Value arr = v_arr_new();
    size_t start = 0, i = 0;
    if (nd == 0) {
        for (i = 0; i < nx; i++) v_arr_pushv(arr, v_str(v_strdup_len(x + i, 1)));
        return arr;
    }
    while (i + nd <= nx) {
        if (strncmp(x + i, d, nd) == 0) {
            v_arr_pushv(arr, v_str(v_strdup_len(x + start, (long long)(i - start))));
            i += nd;
            start = i;
        } else {
            i++;
        }
    }
    v_arr_pushv(arr, v_str(v_strdup_len(x + start, (long long)(nx - start))));
    return arr;
}

static Value v_str_substr(Value s, Value start, Value count) {
    const char *x = v_str_text(s);
    long long nx = (long long)strlen(x);
    long long a = v_to_i(start), n = v_to_i(count);
    if (a < 0) a = 0;
    if (a > nx) a = nx;
    if (n < 0) n = 0;
    if (n > nx - a) n = nx - a;
    return v_str(v_strdup_len(x + a, n));
}

static Value v_str_index(Value s, Value sub) {
    const char *x = v_str_text(s);
    const char *p = strstr(x, v_str_text(sub));
    return v_int(p ? (long long)(p - x) : -1);
}

static char *v_float_text(double x) {
    char buf[96];
    int i;
    int n = snprintf(buf, sizeof(buf), "%.6f", x);
    if (n < 0) return v_strdup("0.0");
    while (n > 0 && buf[n - 1] == '0') n--;
    if (n > 0 && buf[n - 1] == '.') {
        buf[n++] = '0';
    } else {
        for (i = 0; i < n; i++) if (buf[i] == '.') break;
        if (i == n) {
            buf[n++] = '.';
            buf[n++] = '0';
        }
    }
    buf[n] = 0;
    return v_strdup(buf);
}


/* The C backend installs one dispatcher for all generated struct formatters.
 * Keeping the table behind a hook lets the shared runtime stay independent of
 * the number of user structs while `v_to_str` can still recurse into arrays,
 * maps and nested fields. */
static Value (*g_struct_str)(long long sid, Value v);
static Value (*g_enum_str)(long long eid, Value v);

static Value v_to_str(Value v);
static Value v_zero(long long tag);
static Value v_map_new_t(long long tag);

typedef struct MapKeyItem {
    MapEntry *entry;
    char *key;
    long long slot;
} MapKeyItem;

typedef struct MapSortItem {
    MapEntry *entry;
    char *key;
    char *val;
    long long slot;
} MapSortItem;

static int v_map_key_is_num(Value v) {
    return v.tag == 0 || v.tag == 2 || (v.tag >= 10 && v.tag <= 19)
        || v.tag >= T_ENUM_BASE;
}

static double v_map_key_num(Value v) {
    if (v.tag == 18 || v.tag == 19) return v.u.f;
    return (double)v.u.i;
}

/* 签名必须写在一行里：`vtrim` 按行识别函数定义（`def_name` 要求整行以 `) {`
   收尾），跨行签名会让它的函数体被并进邻块、裁剪时整段丢掉。 */
static int v_map_key_cmp(Value ka, const char *sa, long long slota, Value kb, const char *sb, long long slotb) {
    int c;
    if (v_map_key_is_num(ka) && v_map_key_is_num(kb)) {
        double x = v_map_key_num(ka);
        double y = v_map_key_num(kb);
        if (x < y) return -1;
        if (x > y) return 1;
    }
    c = strcmp(sa, sb);
    if (c) return c;
    if (slota < slotb) return -1;
    if (slota > slotb) return 1;
    return 0;
}

static int v_map_key_order_cmp(const void *pa, const void *pb) {
    const MapKeyItem *a = (const MapKeyItem *)pa;
    const MapKeyItem *b = (const MapKeyItem *)pb;
    return v_map_key_cmp(a->entry->key, a->key, a->slot,
                         b->entry->key, b->key, b->slot);
}

static int v_map_sort_cmp(const void *pa, const void *pb) {
    const MapSortItem *a = (const MapSortItem *)pa;
    const MapSortItem *b = (const MapSortItem *)pb;
    int c = v_map_key_cmp(a->entry->key, a->key, a->slot,
                          b->entry->key, b->key, b->slot);
    if (c) return c;
    return strcmp(a->val, b->val);
}

static MapKeyItem *v_map_order(Map *m, long long *count) {
    MapKeyItem *items;
    long long i, n = 0;
    if (!m || m->len == 0) {
        *count = 0;
        return NULL;
    }
    items = (MapKeyItem *)v_alloc((size_t)m->len * sizeof(MapKeyItem));
    if (!items) v_die(VMSG_OOM);
    for (i = 0; i < m->cap; i++) {
        if (!m->entries[i].used) continue;
        items[n].entry = &m->entries[i];
        items[n].key = (char *)v_to_str(m->entries[i].key).u.p;
        items[n].slot = i;
        n++;
    }
    qsort(items, (size_t)n, sizeof(MapKeyItem), v_map_key_order_cmp);
    *count = n;
    return items;
}

static MapSortItem *v_map_sorted(Map *m, long long *count) {
    MapSortItem *items;
    long long i, n = 0;
    if (!m || m->len == 0) {
        *count = 0;
        return NULL;
    }
    items = (MapSortItem *)v_alloc((size_t)m->len * sizeof(MapSortItem));
    if (!items) v_die(VMSG_OOM);
    for (i = 0; i < m->cap; i++) {
        if (!m->entries[i].used) continue;
        items[n].entry = &m->entries[i];
        items[n].key = (char *)v_to_str(m->entries[i].key).u.p;
        items[n].val = (char *)v_to_str(m->entries[i].val).u.p;
        items[n].slot = i;
        n++;
    }
    qsort(items, (size_t)n, sizeof(MapSortItem), v_map_sort_cmp);
    *count = n;
    return items;
}

static Value v_to_str(Value v) {
    if (v.tag == 1) return v;
    if (v.tag == 2) return v_str(v.u.i ? "true" : "false");
    if (v.tag == 20) return v_str("<fn>");
    if (v.tag == 22) {
        char buf[32];
        snprintf(buf, sizeof(buf), "0x%llx",
                 (unsigned long long)(uintptr_t)v.u.p);
        return v_str(v_strdup(buf));
    }
    if (v.tag == 18 || v.tag == 19) return v_str(v_float_text(v.u.f));
    if (v.tag == 0 || (v.tag >= 10 && v.tag <= 17)) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%lld", v.u.i);
        return v_str(v_strdup(buf));
    }
    if (v.tag == 3) {
        Arr *a = (Arr *)v.u.p;
        if (!a || a->len == 0) return v_str("[]");
        {
            long long i;
            char *out = v_strdup("[");
            for (i = 0; i < a->len; i++) {
                Value item = a->data[i];
                Value s = v_to_str(item);
                const char *si = (const char *)s.u.p;
                char *n = (char *)v_alloc(strlen(out) + strlen(si) + 4);
                if (!n) v_die(VMSG_OOM);
                strcpy(n, out);
                if (i) strcat(n, ", ");
                strcat(n, si);
                out = n;
            }
            {
                char *closed = (char *)v_alloc(strlen(out) + 2);
                if (!closed) v_die(VMSG_OOM);
                strcpy(closed, out);
                strcat(closed, "]");
                return v_str(closed);
            }
        }
    }
    if (v.tag == 4) {
        Map *m = (Map *)v.u.p;
        if (!m || m->len == 0) return v_str("{}");
        {
            long long i, n = 0;
            int first = 1;
            char *out = v_strdup("{");
            MapSortItem *items = v_map_sorted(m, &n);
            for (i = 0; i < n; i++) {
                const char *ksi = items[i].key;
                const char *vsi = items[i].val;
                char *s;
                if (!first) {
                    s = (char *)v_alloc(strlen(out) + 3);
                    if (!s) v_die(VMSG_OOM);
                    strcpy(s, out);
                    strcat(s, ", ");
                    out = s;
                }
                first = 0;
                s = (char *)v_alloc(strlen(out) + strlen(ksi) + strlen(vsi) + 4);
                if (!s) v_die(VMSG_OOM);
                strcpy(s, out);
                strcat(s, ksi);
                strcat(s, ": ");
                strcat(s, vsi);
                out = s;
            }
            v_free(items);
            {
                char *closed = (char *)v_alloc(strlen(out) + 2);
                if (!closed) v_die(VMSG_OOM);
                strcpy(closed, out);
                strcat(closed, "}");
                return v_str(closed);
            }
        }
    }
    if (v.tag >= T_ENUM_BASE) {
        if (g_enum_str) return g_enum_str(v.tag - T_ENUM_BASE, v);
        return v_str("<enum>");
    }
    if (v.tag >= 100) {
        if (g_struct_str) return g_struct_str(v.tag - 100, v);
        return v_str("<struct>");
    }
    return v_str("void");
}

static Value v_cast(Value v, long long tag) {
    if (v.tag == tag) return v;
    switch (tag) {
        case 0: return v_int(v_to_i(v));
        case 1: return v_to_str(v);
        case 2: return v_bool(v_truth(v));
        case 3: return v;
        case 10: { signed char x = (signed char)v_to_i(v); return v_int((long long)x); }
        case 11: { short x = (short)v_to_i(v); return v_int((long long)x); }
        case 12: { int x = (int)v_to_i(v); return v_int((long long)x); }
        case 13: return v_int(v_to_i(v));
        case 14: { unsigned char x = (unsigned char)v_to_i(v); return v_int((long long)x); }
        case 15: { unsigned short x = (unsigned short)v_to_i(v); return v_int((long long)x); }
        case 16: { unsigned int x = (unsigned int)v_to_i(v); return v_int((long long)x); }
        case 17: return v_int(v_to_i(v));
        case 18: return v_float_tag((double)(float)v_to_d(v), 18);
        case 19: return v_float_tag(v_to_d(v), 19);
        default: return v;
    }
}

static Value v_zero(long long tag);
static Value v_map_new_t(long long tag);

/* Sum types keep the tag of the member they currently hold, so `as` only has
   to verify that tag before handing the value to the caller. */
static Value v_sum_check(Value v, long long tag, const char *msg) {
    if (v.tag != tag) v_die(msg);
    return v;
}

static Value v_add(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        Value sa = v_to_str(a), sb = v_to_str(b);
        const char *x = (const char *)sa.u.p, *y = (const char *)sb.u.p;
        char *p = (char *)v_alloc(strlen(x) + strlen(y) + 1);
        if (!p) v_die(VMSG_OOM);
        strcpy(p, x); strcat(p, y);
        return v_str(p);
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) + v_to_d(b));
    return v_int(v_to_i(a) + v_to_i(b));
}

static Value v_sub(Value a, Value b) {
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) - v_to_d(b));
    return v_int(v_to_i(a) - v_to_i(b));
}

static Value v_mul(Value a, Value b) {
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) * v_to_d(b));
    return v_int(v_to_i(a) * v_to_i(b));
}

static Value v_div(Value a, Value b) {
    long long d = v_to_i(b);
    if (d == 0) v_die(VMSG_DIV_ZERO);
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) / (double)d);
    return v_int(v_to_i(a) / d);
}

static Value v_mod(Value a, Value b) {
    long long d = v_to_i(b);
    if (d == 0) v_die(VMSG_DIV_ZERO);
    return v_int(v_to_i(a) % d);
}

static Value v_neg(Value a) {
    if (a.tag == 18 || a.tag == 19) return v_float(-a.u.f);
    return v_int(-v_to_i(a));
}

static Value v_not(Value a) {
    return v_bool(!v_truth(a));
}

static Value v_eq(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        if (a.tag != 1 || b.tag != 1) return v_bool(0);
        return v_bool(strcmp((const char *)a.u.p, (const char *)b.u.p) == 0);
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_bool(v_to_d(a) == v_to_d(b));
    return v_bool(v_to_i(a) == v_to_i(b));
}

static Value v_ne(Value a, Value b) { return v_bool(!v_truth(v_eq(a, b))); }

static int v_cmp(Value a, Value b, int *ok) {
    *ok = 1;
    if (a.tag == 1 && b.tag == 1) {
        int c = strcmp((const char *)a.u.p, (const char *)b.u.p);
        return c < 0 ? -1 : (c > 0 ? 1 : 0);
    }
    if (a.tag == 1 || b.tag == 1) { *ok = 0; return 0; }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19) {
        double x = v_to_d(a), y = v_to_d(b);
        return x < y ? -1 : (x > y ? 1 : 0);
    }
    long long x = v_to_i(a), y = v_to_i(b);
    return x < y ? -1 : (x > y ? 1 : 0);
}

static Value v_lt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die(VMSG_TYPE_MISMATCH); return v_bool(c < 0); }
static Value v_le(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die(VMSG_TYPE_MISMATCH); return v_bool(c <= 0); }
static Value v_gt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die(VMSG_TYPE_MISMATCH); return v_bool(c > 0); }
static Value v_ge(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die(VMSG_TYPE_MISMATCH); return v_bool(c >= 0); }

static Value v_inc(Value a, long long d) {
    Value r = v_add(a, v_int(d));
    r.tag = a.tag;
    return r;
}

static Value v_arr_new(void) {
    Arr *a = (Arr *)v_alloc(sizeof(Arr));
    if (!a) v_die(VMSG_OOM);
    a->len = 0;
    a->cap = 0;
    a->data = NULL;
    return v_obj(3, a);
}

static Value v_arr_pushv(Value arr, Value item) {
    Arr *a;
    if (arr.tag != 3 || !arr.u.p) v_die(VMSG_PUSH_NON_ARRAY);
    a = (Arr *)arr.u.p;
    if (a->len == a->cap) {
        long long nc = a->cap ? a->cap * 2 : 8;
        Value *nd = (Value *)v_realloc(a->data, (size_t)nc * sizeof(Value));
        if (!nd) v_die(VMSG_OOM);
        a->data = nd;
        a->cap = nc;
    }
    a->data[a->len++] = item;
    return arr;
}

static Value v_arr_make(long long n, ...) {
    Value arr = v_arr_new();
    va_list ap;
    long long i;
    va_start(ap, n);
    for (i = 0; i < n; i++) v_arr_pushv(arr, va_arg(ap, Value));
    va_end(ap);
    return arr;
}

/* Pack the extra arguments of a variadic call into a `[]T`.
 * The items come as a Value array rather than C varargs: Value is a 16-byte
 * struct, and TinyCC 0.9.27 mis-passes struct varargs on Windows x64. */
static Value v_arr_pack(long long n, Value *items) {
    Value arr = v_arr_new();
    long long i;
    for (i = 0; i < n; i++) v_arr_pushv(arr, items[i]);
    return arr;
}

static Value v_arr_fixed(long long n, long long tag) {
    Arr *a = (Arr *)v_alloc(sizeof(Arr));
    long long i;
    if (!a) v_die(VMSG_OOM);
    a->len = n;
    a->cap = n;
    a->data = n ? (Value *)v_zalloc(sizeof(Value) * (long long)n) : NULL;
    if (n && !a->data) v_die(VMSG_OOM);
    for (i = 0; i < n; i++) a->data[i] = v_zero(tag);
    return v_obj(3, a);
}

static int v_arr_cmp_value(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        if (a.tag != 1 || b.tag != 1) return a.tag < b.tag ? -1 : 1;
        int c = strcmp((const char *)a.u.p, (const char *)b.u.p);
        return c < 0 ? -1 : c > 0;
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19) {
        double x = v_to_d(a), y = v_to_d(b);
        return x < y ? -1 : x > y;
    }
    {
        long long x = v_to_i(a), y = v_to_i(b);
        return x < y ? -1 : x > y;
    }
}

static int v_arr_cmp_item(const void *pa, const void *pb) {
    return v_arr_cmp_value(*(const Value *)pa, *(const Value *)pb);
}

static Value v_arr_sort(Value arr) {
    Arr *a;
    if (arr.tag != 3 || !arr.u.p) v_die(VMSG_SORT_NON_ARRAY);
    a = (Arr *)arr.u.p;
    if (a->len > 1) qsort(a->data, (size_t)a->len, sizeof(Value), v_arr_cmp_item);
    return arr;
}

static Value v_arr_sorted(Value arr) {
    Arr *a;
    Value out;
    long long i;
    if (arr.tag != 3 || !arr.u.p) v_die(VMSG_SORT_NON_ARRAY);
    a = (Arr *)arr.u.p;
    out = v_arr_new();
    for (i = 0; i < a->len; i++) v_arr_pushv(out, a->data[i]);
    return v_arr_sort(out);
}

static Value v_shl(Value a, Value b) {
    return v_int(v_to_i(a) << (v_to_i(b) & 63));
}

static Value v_shr(Value a, Value b) {
    return v_int(v_to_i(a) >> (v_to_i(b) & 63));
}

/* ------------------------------------------------------------- map
 * Map is a separate `Value` tag (4).  Keys are hashed by value, not pointer,
 * so strings compare with strcmp.  Capacity is always a power of two and
 * collision resolution is linear probing.  Iteration order is unspecified.
 */

static unsigned long long v_key_hash(Value k) {
    if (k.tag == 1) {
        const char *s = (const char *)k.u.p;
        unsigned long long h = 1469598103934665603ULL;
        while (s && *s) {
            h ^= (unsigned long long)(unsigned char)*s++;
            h *= 1099511628211ULL;
        }
        return h;
    }
    if (k.tag == 18 || k.tag == 19) {
        union { double d; unsigned long long u; } x;
        x.d = k.u.f;
        return x.u;
    }
    return (unsigned long long)v_to_i(k);
}

static int v_key_eq(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        if (a.tag != 1 || b.tag != 1) return 0;
        return strcmp((const char *)a.u.p, (const char *)b.u.p) == 0;
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_to_d(a) == v_to_d(b);
    return v_to_i(a) == v_to_i(b);
}

static Value v_map_new(void) {
    Map *m = (Map *)v_alloc(sizeof(Map));
    if (!m) v_die(VMSG_OOM);
    m->len = 0;
    m->cap = 0;
    m->entries = NULL;
    m->default_tag = 0;
    return v_obj(4, m);
}

// 空 map 没有插入可推断零值类型，由生成器在创建处显式给出 default_tag。
static Value v_map_new_t(long long tag) {
    Value m = v_map_new();
    if (m.u.p) ((Map *)m.u.p)->default_tag = tag;
    return m;
}
static long long v_map_find(Map *m, Value key, unsigned long long h) {
    long long mask, i;
    if (!m || m->cap == 0) return -1;
    mask = m->cap - 1;
    i = (long long)(h & (unsigned long long)mask);
    for (;;) {
        MapEntry *e = &m->entries[i];
        if (!e->used) return -1;
        if (v_key_eq(e->key, key)) return i;
        i = (i + 1) & mask;
    }
}

static void v_map_rehash(Map *m, long long ncap) {
    MapEntry *old = m->entries;
    long long ocap = m->cap;
    long long i;
    m->entries = (MapEntry *)v_zalloc(sizeof(MapEntry) * (long long)ncap);
    if (!m->entries) v_die(VMSG_OOM);
    m->cap = ncap;
    for (i = 0; i < ocap; i++) {
        if (old[i].used) {
            unsigned long long h = v_key_hash(old[i].key);
            long long mask = ncap - 1;
            long long j = (long long)(h & (unsigned long long)mask);
            while (m->entries[j].used) j = (j + 1) & mask;
            m->entries[j] = old[i];
        }
    }
    v_free(old);
}

static Value v_map_set(Value map, Value key, Value val) {
    Map *m;
    unsigned long long h;
    long long i;
    if (map.tag != 4 || !map.u.p) v_die(VMSG_ASSIGN_NON_MAP);
    m = (Map *)map.u.p;
    h = v_key_hash(key);
    i = v_map_find(m, key, h);
    if (i >= 0) {
        m->entries[i].val = val;
        return val;
    }
    if (m->cap == 0) v_map_rehash(m, 8);
    else if ((m->len + 1) * 4 >= m->cap * 3) v_map_rehash(m, m->cap * 2);
    h = v_key_hash(key);
    {
        long long mask = m->cap - 1;
        i = (long long)(h & (unsigned long long)mask);
        while (m->entries[i].used) i = (i + 1) & mask;
    }
    m->entries[i].key = key;
    m->entries[i].val = val;
    m->entries[i].used = 1;
    if (m->len == 0) m->default_tag = val.tag;
    m->len++;
    return val;
}

static Value v_map_get(Value map, Value key) {
    Map *m;
    long long i;
    if (map.tag != 4 || !map.u.p) v_die(VMSG_INDEX_NON_MAP);
    m = (Map *)map.u.p;
    i = v_map_find(m, key, v_key_hash(key));
    if (i < 0) return v_zero(m->default_tag);
    return m->entries[i].val;
}

static void v_map_delete(Value map, Value key) {
    Map *m;
    long long i, j, mask;
    if (map.tag != 4 || !map.u.p) v_die(VMSG_INDEX_NON_MAP);
    m = (Map *)map.u.p;
    i = v_map_find(m, key, v_key_hash(key));
    if (i < 0) return;
    m->len--;
    mask = m->cap - 1;
    j = (i + 1) & mask;
    /* Backward-shift deletion keeps every probe chain reachable without
     * tombstones: move a later entry into the hole only when its home slot is
     * outside the circular interval (hole, entry]. */
    while (m->entries[j].used) {
        long long home = (long long)(v_key_hash(m->entries[j].key) &
                                     (unsigned long long)mask);
        int move;
        if (i <= j) move = (home <= i || home > j);
        else move = (home <= i && home > j);
        if (move) {
            m->entries[i] = m->entries[j];
            i = j;
        }
        j = (j + 1) & mask;
    }
    memset(&m->entries[i], 0, sizeof(MapEntry));
}

static Value v_map_keys(Value map) {
    Map *m;
    MapKeyItem *items;
    Value out;
    long long i, n = 0;
    if (map.tag != 4 || !map.u.p) v_die(VMSG_INDEX_NON_MAP);
    m = (Map *)map.u.p;
    out = v_arr_new();
    items = v_map_order(m, &n);
    for (i = 0; i < n; i++) v_arr_pushv(out, items[i].entry->key);
    v_free(items);
    return out;
}

static Value v_map_values(Value map) {
    Map *m;
    MapKeyItem *items;
    Value out;
    long long i, n = 0;
    if (map.tag != 4 || !map.u.p) v_die(VMSG_INDEX_NON_MAP);
    m = (Map *)map.u.p;
    out = v_arr_new();
    items = v_map_order(m, &n);
    for (i = 0; i < n; i++) v_arr_pushv(out, items[i].entry->val);
    v_free(items);
    return out;
}

static Value v_map_make(long long n, ...) {
    Value map = v_map_new();
    va_list ap;
    long long i;
    va_start(ap, n);
    for (i = 0; i < n; i++) {
        Value key = va_arg(ap, Value);
        Value val = va_arg(ap, Value);
        v_map_set(map, key, val);
    }
    va_end(ap);
    return map;
}

static Value v_in(Value needle, Value container) {
    if (container.tag == 4 && container.u.p) {
        Map *m = (Map *)container.u.p;
        return v_bool(v_map_find(m, needle, v_key_hash(needle)) >= 0);
    }
    if (container.tag == 3 && container.u.p) {
        Arr *a = (Arr *)container.u.p;
        for (long long i = 0; i < a->len; i++)
            if (v_truth(v_eq(a->data[i], needle))) return v_bool(1);
        return v_bool(0);
    }
    if (container.tag == 1 && needle.tag == 1) {
        return v_bool(strstr((const char *)container.u.p, (const char *)needle.u.p) != NULL);
    }
    return v_bool(0);
}

static Value v_slice(Value base, Value start, Value end) {
    long long s = v_to_i(start);
    long long e = v_to_i(end);
    long long n = 0;
    if (base.tag == 1) {
        const char *str = (const char *)base.u.p;
        n = (long long)strlen(str);
        if (s < 0 || e < s || e > n) v_die(VMSG_SLICE_BOUNDS);
        return v_str(v_strdup_len(str + s, e - s));
    }
    if (base.tag == 3 && base.u.p) {
        Arr *a = (Arr *)base.u.p;
        Value out = v_arr_new();
        n = a->len;
        if (s < 0 || e < s || e > n) v_die(VMSG_SLICE_BOUNDS);
        for (long long i = s; i < e; i++) v_arr_pushv(out, a->data[i]);
        return out;
    }
    v_die(VMSG_SLICE_NON_ARRAY);
    return v_int(0);
}

static Value v_index(Value base, Value idx) {
    long long i = v_to_i(idx);
    if (base.tag == 4) return v_map_get(base, idx);
    if (base.tag == 1) {
        const char *s = (const char *)base.u.p;
        long long n = (long long)strlen(s);
        if (i < 0 || i >= n) v_die(VMSG_INDEX_BOUNDS);
        return v_str(v_strdup_len(s + i, 1));
    }
    if (base.tag == 3 && base.u.p) {
        Arr *a = (Arr *)base.u.p;
        if (i < 0 || i >= a->len) v_die(VMSG_INDEX_BOUNDS);
        return a->data[i];
    }
    v_die(VMSG_INDEX_NON_ARRAY);
    return v_int(0);
}

static Value v_set_index(Value base, Value idx, Value item) {
    long long i = v_to_i(idx);
    if (base.tag == 4) return v_map_set(base, idx, item);
    if (base.tag != 3 || !base.u.p) v_die(VMSG_INDEX_NON_ARRAY);
    Arr *a = (Arr *)base.u.p;
    if (i < 0 || i >= a->len) v_die(VMSG_INDEX_BOUNDS);
    a->data[i] = item;
    return item;
}

static Value v_len(Value v) {
    if (v.tag == 1) return v_int((long long)strlen((const char *)v.u.p));
    if (v.tag == 3 && v.u.p) return v_int(((Arr *)v.u.p)->len);
    if (v.tag == 4 && v.u.p) return v_int(((Map *)v.u.p)->len);
    return v_int(0);
}

static void v_print_value(Value v, FILE *f) {
    if (v.tag == 1) {
        fputs((const char *)v.u.p, f);
    } else if (v.tag == 2) {
        fputs(v.u.i ? "true" : "false", f);
    } else if (v.tag == 18 || v.tag == 19) {
        char *s = v_float_text(v.u.f);
        fputs(s, f);
        v_free(s);
    } else if (v.tag == 3 && v.u.p) {
        Arr *a = (Arr *)v.u.p;
        fputc('[', f);
        for (long long i = 0; i < a->len; i++) {
            if (i) fputs(", ", f);
            v_print_value(a->data[i], f);
        }
        fputc(']', f);
    } else if (v.tag == 4 && v.u.p) {
        Map *m = (Map *)v.u.p;
        long long i, n = 0;
        int first = 1;
        MapSortItem *items = v_map_sorted(m, &n);
        fputc('{', f);
        for (i = 0; i < n; i++) {
            if (!first) fputs(", ", f);
            first = 0;
            fputs(items[i].key, f);
            fputs(": ", f);
            fputs(items[i].val, f);
        }
        fputc('}', f);
        v_free(items);
    } else if (v.tag == 20) {
        fputs("<fn>", f);
    } else if (v.tag == 22) {
        fprintf(f, "0x%llx", (unsigned long long)(uintptr_t)v.u.p);
    } else if (v.tag == 21 && v.u.p) {
        fputs("<closure>", f);
    } else if (v.tag >= T_ENUM_BASE) {
        if (g_enum_str) {
            Value s = g_enum_str(v.tag - T_ENUM_BASE, v);
            fputs((const char *)s.u.p, f);
        } else {
            fputs("<enum>", f);
        }
    } else if (v.tag >= 100) {
        if (g_struct_str) {
            Value s = g_struct_str(v.tag - 100, v);
            fputs((const char *)s.u.p, f);
        } else {
            fputs("<struct>", f);
        }
    } else {
        fprintf(f, "%lld", v.u.i);
    }
}

static void v_print_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stdout);
        v_print_value(args[i], stdout);
    }
}

static void v_println_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stdout);
        v_print_value(args[i], stdout);
    }
    fputc('\n', stdout);
}

static void v_eprintln_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stderr);
        v_print_value(args[i], stderr);
    }
    fputc('\n', stderr);
}

static Value v_argc(void) { return v_int(g_argc); }

static Value v_arg(Value n) {
    long long i = v_to_i(n);
    if (i < 0 || i >= g_argc || !g_argv[i]) return v_str("");
    return v_str(g_argv[i]);
}

static Value v_chr(Value n) {
    char *p = (char *)v_alloc(2);
    if (!p) v_die(VMSG_OOM);
    p[0] = (char)v_to_i(n);
    p[1] = 0;
    return v_str(p);
}

static Value v_exit(Value n) {
    exit((int)v_to_i(n));
    return v_void();
}

static Value v_read_file(Value path) {
    const char *p = (const char *)v_to_str(path).u.p;
    FILE *f = fopen(p, "rb");
    long n;
    char *buf;
    if (!f) return v_str("");
    fseek(f, 0, SEEK_END);
    n = ftell(f);
    fseek(f, 0, SEEK_SET);
    buf = (char *)v_alloc((size_t)n + 1);
    if (!buf) { fclose(f); v_die(VMSG_OOM); }
    if (n > 0) fread(buf, 1, (size_t)n, f);
    buf[n] = 0;
    fclose(f);
    return v_str(buf);
}

static Value v_write_file(Value path, Value data, int append_mode) {
    const char *p = (const char *)v_to_str(path).u.p;
    const char *d = (const char *)v_to_str(data).u.p;
    FILE *f = fopen(p, append_mode ? "ab" : "wb");
    if (!f) return v_bool(0);
    fwrite(d, 1, strlen(d), f);
    fclose(f);
    return v_bool(1);
}

/* C FFI shims: plain C strings in/out, used by `vlib/os` through `fn C.*`. */
char *v_ffi_read_file(const char *path) {
    Value v = v_read_file(v_str((char *)path));
    return (char *)v.u.p;
}

int v_ffi_write_file(const char *path, const char *text) {
    return (int)v_to_i(v_write_file(v_str((char *)path), v_str((char *)text), 0));
}

/* Filesystem shims.  Every predicate returns 1 for true / success. */
static char *v_ffi_copy(const char *s) {
    size_t n = strlen(s) + 1;
    char *p = (char *)v_alloc(n);
    if (!p) v_die(VMSG_OOM);
    memcpy(p, s, n);
    return p;
}

int v_ffi_exists(const char *path) {
    struct stat st;
    return stat(path, &st) == 0;
}

int v_ffi_is_dir(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && V_STAT_ISDIR(st.st_mode);
}

int v_ffi_mkdir(const char *path) {
#ifdef _WIN32
    return _mkdir(path) == 0;
#else
    return mkdir(path, 0777) == 0;
#endif
}

int v_ffi_rmdir(const char *path) {
#ifdef _WIN32
    return _rmdir(path) == 0;
#else
    return rmdir(path) == 0;
#endif
}

int v_ffi_rm(const char *path) {
    return remove(path) == 0;
}

int v_ffi_rename(const char *from, const char *to) {
    if (rename(from, to) == 0) return 1;
#ifdef _WIN32
    /* Windows `rename` refuses to replace an existing target. */
    remove(to);
    return rename(from, to) == 0;
#else
    return 0;
#endif
}

/* 二进制文件复制：构建缓存要把可执行文件搬进条目目录。不能走 read_file，
   那条路径按 C 字符串处理，正文里的 NUL 会截断。0 表示成功。 */
int v_ffi_copy_file(const char *from, const char *to) {
    FILE *in = fopen(from, "rb");
    char buf[65536];
    size_t n;
    int rc = 0;
    if (!in) return 1;
    FILE *out = fopen(to, "wb");
    if (!out) {
        fclose(in);
        return 2;
    }
    while ((n = fread(buf, 1, sizeof buf, in)) > 0) {
        if (fwrite(buf, 1, n, out) != n) {
            rc = 3;
            break;
        }
    }
    fclose(in);
    if (fclose(out) != 0 && rc == 0) rc = 3;
    return rc;
}

/* 文件字节数；读不到给 -1。构建缓存的 `--cache-stats` 用它统计占用。 */
int v_ffi_file_size(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0) return -1;
    return (int)st.st_size;
}

char *v_ffi_getwd(void) {
    char buf[4096];
#ifdef _WIN32
    if (!_getcwd(buf, sizeof(buf))) buf[0] = 0;
#else
    if (!getcwd(buf, sizeof(buf))) buf[0] = 0;
#endif
    return v_ffi_copy(buf);
}

/* 当前可执行文件的路径，供自举驱动反推仓库根（> `bin/vlang.exe` -> 仓库）。
   Windows 下手写声明，避免为两个类型拖进整份 <windows.h>。 */
char *v_exe_path(void) {
    char buf[4096];
#ifdef _WIN32
    __declspec(dllimport) unsigned long __stdcall GetModuleFileNameA(void *module,
                                                                  char *name,
                                                                  unsigned long size);
    unsigned long n = GetModuleFileNameA(0, buf, (unsigned long)sizeof(buf));
    if (n == 0 || n >= sizeof(buf)) buf[0] = 0;
#else
    long n = (long)readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0) {
        buf[0] = 0;
    } else {
        buf[n] = 0;
    }
#endif
    return v_ffi_copy(buf);
}

/* Directory listing as newline separated names: `[]string` has no FFI mapping. */
char *v_ffi_ls(const char *path) {
    size_t cap = 256;
    size_t len = 0;
    char *out = (char *)v_alloc(cap);
    if (!out) v_die(VMSG_OOM);
    out[0] = 0;
#ifdef _WIN32
    {
        size_t plen = strlen(path);
        char *pattern = (char *)v_alloc(plen + 3);
        intptr_t handle;
        struct _finddata_t fd;
        if (!pattern) v_die(VMSG_OOM);
        memcpy(pattern, path, plen);
        pattern[plen] = '\\';
        pattern[plen + 1] = '*';
        pattern[plen + 2] = 0;
        handle = _findfirst(pattern, &fd);
        v_free(pattern);
        if (handle == -1) return out;
        do {
            const char *name = fd.name;
            size_t nl;
            if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) continue;
            nl = strlen(name);
            if (len + nl + 2 > cap) {
                while (len + nl + 2 > cap) cap = cap * 2;
                out = (char *)v_realloc(out, cap);
                if (!out) v_die(VMSG_OOM);
            }
            if (len) out[len++] = '\n';
            memcpy(out + len, name, nl);
            len += nl;
            out[len] = 0;
        } while (_findnext(handle, &fd) == 0);
        _findclose(handle);
    }
#else
    {
        DIR *dir = opendir(path);
        struct dirent *entry;
        if (!dir) return out;
        while ((entry = readdir(dir)) != NULL) {
            const char *name = entry->d_name;
            size_t nl;
            if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) continue;
            nl = strlen(name);
            if (len + nl + 2 > cap) {
                while (len + nl + 2 > cap) cap = cap * 2;
                out = (char *)v_realloc(out, cap);
                if (!out) v_die(VMSG_OOM);
            }
            if (len) out[len++] = '\n';
            memcpy(out + len, name, nl);
            len += nl;
            out[len] = 0;
        }
        closedir(dir);
    }
#endif
    return out;
}

/* -*- mode: c -*-
 * ------------------------------------------------- threads & synchronisation
 * P3 foundation. A `Mutex` in V is a struct holding one voidptr, so copying the
 * struct shares the state and nothing needs a reference count; the runtime owns
 * the block and frees it in `free`.
 *
 * TCC constraints (all verified by probes, not assumed): no __sync/__atomic
 * builtins, only a pre-Vista kernel32 import library -- CreateEventW and the
 * CRITICAL_SECTION family resolve, but InitializeConditionVariable,
 * AcquireSRWLock* and even InterlockedExchange/InterlockedExchangeAdd all fail
 * to load with 0xC0000139 STATUS_ENTRYPOINT_NOT_FOUND. `__declspec(dllimport)`
 * also makes TCC emit an import stub for every declaration even when unused,
 * so declarations here stay plain extern. Everything therefore builds on
 * critical sections and event objects, and the "atomic" counter is lock-based.
 */
#if defined(_WIN32)
typedef unsigned long (__stdcall *VThreadProc)(void *);
void *__stdcall CreateThread(void *, unsigned long, VThreadProc, void *, unsigned long, unsigned long *);
unsigned long __stdcall WaitForSingleObject(void *, unsigned long);
int __stdcall CloseHandle(void *);
void __stdcall InitializeCriticalSection(void *);
void __stdcall EnterCriticalSection(void *);
int __stdcall TryEnterCriticalSection(void *);
void __stdcall LeaveCriticalSection(void *);
void __stdcall DeleteCriticalSection(void *);
void *__stdcall CreateEventW(void *, int, int, void *);
int __stdcall SetEvent(void *);
void __stdcall Sleep(unsigned long);
unsigned long __stdcall GetCurrentThreadId(void);
#define V_WAIT_FOREVER 0xFFFFFFFFUL
#else
#include <pthread.h>
#include <unistd.h>
#include <time.h>
#endif

/* Opaque box for platform locks: CRITICAL_SECTION is 40 bytes on x64,
 * pthread_mutex_t 40. 128 leaves room to grow without touching callers. */
#define V_SYNC_BOX 128

static void *v_sync_block(long long size) {
    void *p = v_zalloc(size);
    memset(p, 0, (size_t)size);
    return p;
}

/* ---- mutex ---- */
static void *v_mutex_new(void) {
    void *m = v_sync_block(V_SYNC_BOX);
#if defined(_WIN32)
    InitializeCriticalSection(m);
#else
    if (pthread_mutex_init((pthread_mutex_t *)m, NULL) != 0) v_die(VMSG_MUTEX_FAILED);
#endif
    return m;
}

static void v_mutex_lock(void *m) {
#if defined(_WIN32)
    EnterCriticalSection(m);
#else
    pthread_mutex_lock((pthread_mutex_t *)m);
#endif
}

static long long v_mutex_try_lock(void *m) {
#if defined(_WIN32)
    return TryEnterCriticalSection(m) ? 1 : 0;
#else
    return pthread_mutex_trylock((pthread_mutex_t *)m) == 0 ? 1 : 0;
#endif
}

static void v_mutex_unlock(void *m) {
#if defined(_WIN32)
    LeaveCriticalSection(m);
#else
    pthread_mutex_unlock((pthread_mutex_t *)m);
#endif
}

static void v_mutex_free(void *m) {
    if (!m) return;
#if defined(_WIN32)
    DeleteCriticalSection(m);
#else
    pthread_mutex_destroy((pthread_mutex_t *)m);
#endif
    v_free(m);
}

/* ---- condition variable ----
 * Windows has no condition variable in TCC's import library, so this is an
 * auto-reset event plus an explicit waiter count: broadcast sets the event once
 * per waiter, which is exactly what an auto-reset event can express. Spurious
 * wake-ups are possible (a token left over from a signal issued before the wait
 * started), so callers must re-check their predicate in a loop -- plain condvar
 * hygiene, and the wait-group loop below does exactly that. */
#if defined(_WIN32)
typedef struct VCond {
    void *event;
    void *lock;
    long long waiters;
} VCond;

static void *v_cond_new(void) {
    VCond *c = (VCond *)v_sync_block(sizeof(VCond));
    c->event = CreateEventW(NULL, 0, 0, NULL);
    if (!c->event) v_die(VMSG_COND_FAILED);
    c->lock = v_mutex_new();
    return c;
}

static void v_cond_wait(void *h, void *m) {
    VCond *c = (VCond *)h;
    v_mutex_lock(c->lock);
    c->waiters++;
    v_mutex_unlock(c->lock);
    v_mutex_unlock(m);
    WaitForSingleObject(c->event, V_WAIT_FOREVER);
    v_mutex_lock(c->lock);
    c->waiters--;
    v_mutex_unlock(c->lock);
    v_mutex_lock(m);
}

static void v_cond_signal(void *h) {
    SetEvent(((VCond *)h)->event);
}

static void v_cond_broadcast(void *h) {
    VCond *c = (VCond *)h;
    long long n;
    v_mutex_lock(c->lock);
    n = c->waiters;
    v_mutex_unlock(c->lock);
    while (n-- > 0) SetEvent(c->event);
}

static void v_cond_free(void *h) {
    VCond *c = (VCond *)h;
    if (!c) return;
    CloseHandle(c->event);
    v_mutex_free(c->lock);
    v_free(c);
}
#else
typedef struct VCond {
    pthread_cond_t cond;
    long long waiters;
} VCond;

static void *v_cond_new(void) {
    VCond *c = (VCond *)v_sync_block(sizeof(VCond));
    if (pthread_cond_init(&c->cond, NULL) != 0) v_die(VMSG_COND_FAILED);
    return c;
}

static void v_cond_wait(void *h, void *m) {
    pthread_cond_wait(&((VCond *)h)->cond, (pthread_mutex_t *)m);
}

static void v_cond_signal(void *h) {
    pthread_cond_signal(&((VCond *)h)->cond);
}

static void v_cond_broadcast(void *h) {
    pthread_cond_broadcast(&((VCond *)h)->cond);
}

static void v_cond_free(void *h) {
    if (!h) return;
    pthread_cond_destroy(&((VCond *)h)->cond);
    v_free(h);
}
#endif

/* ---- wait group ---- */
typedef struct VWaitGroup {
    void *mutex;
    void *cond;
    long long count;
} VWaitGroup;

static void *v_wg_new(void) {
    VWaitGroup *wg = (VWaitGroup *)v_sync_block(sizeof(VWaitGroup));
    wg->mutex = v_mutex_new();
    wg->cond = v_cond_new();
    return wg;
}

static void v_wg_add(void *h, long long n) {
    VWaitGroup *wg = (VWaitGroup *)h;
    v_mutex_lock(wg->mutex);
    wg->count += n;
    if (wg->count < 0) wg->count = 0;
    if (wg->count == 0) v_cond_broadcast(wg->cond);
    v_mutex_unlock(wg->mutex);
}

static void v_wg_done(void *h) {
    v_wg_add(h, -1);
}

static void v_wg_wait(void *h) {
    VWaitGroup *wg = (VWaitGroup *)h;
    v_mutex_lock(wg->mutex);
    while (wg->count > 0) v_cond_wait(wg->cond, wg->mutex);
    v_mutex_unlock(wg->mutex);
}

static void v_wg_free(void *h) {
    VWaitGroup *wg = (VWaitGroup *)h;
    if (!wg) return;
    v_mutex_free(wg->mutex);
    v_cond_free(wg->cond);
    v_free(wg);
}

/* ---- counter ----
 * No hardware atomics available (see the note at the top), so this is a mutex
 * plus a long long. Still linearisable, still shareable by copying the handle,
 * just not lock-free -- documented as such in vlib/sync. */
typedef struct VCounter {
    void *mutex;
    long long value;
} VCounter;

static void *v_counter_new(long long initial) {
    VCounter *c = (VCounter *)v_sync_block(sizeof(VCounter));
    c->mutex = v_mutex_new();
    c->value = initial;
    return c;
}

static long long v_counter_add(void *h, long long delta) {
    VCounter *c = (VCounter *)h;
    long long old;
    v_mutex_lock(c->mutex);
    old = c->value;
    c->value = old + delta;
    v_mutex_unlock(c->mutex);
    return old;
}

static long long v_counter_load(void *h) {
    VCounter *c = (VCounter *)h;
    long long v;
    v_mutex_lock(c->mutex);
    v = c->value;
    v_mutex_unlock(c->mutex);
    return v;
}

static void v_counter_store(void *h, long long value) {
    VCounter *c = (VCounter *)h;
    v_mutex_lock(c->mutex);
    c->value = value;
    v_mutex_unlock(c->mutex);
}

static void v_counter_free(void *h) {
    VCounter *c = (VCounter *)h;
    if (!c) return;
    v_mutex_free(c->mutex);
    v_free(c);
}

/* ---- threads ---- */
typedef struct VThreadTask {
    Value fn;
} VThreadTask;

typedef struct VThreadHandle {
#if defined(_WIN32)
    void *handle;
#else
    pthread_t tid;
#endif
    VThreadTask *task;
} VThreadHandle;

/* One definition, not two under #if: the reachability pass in rt_trim.py only
 * recognises a definition whose signature is a single line, and anything it
 * cannot parse is kept unconditionally. */
#if defined(_WIN32)
#define V_THREAD_RET unsigned long __stdcall
#else
#define V_THREAD_RET void *
#endif

static V_THREAD_RET v_thread_tramp(void *arg) {
    VThreadTask *t = (VThreadTask *)arg;
    v_fn_call(t->fn, NULL, 0);
    v_free(t);
    return 0;
}

/* Takes the callable as a raw bit pattern: the FFI layer of this compiler only
 * marshals scalar types, and a function value is a tagged Value whose payload
 * is the VFn pointer. Rebuilding the Value here keeps the bridge one function
 * wide instead of teaching the FFI about function types. */
static void *v_thread_start_bits(long long bits) {
    VThreadHandle *h = (VThreadHandle *)v_sync_block(sizeof(VThreadHandle));
    VThreadTask *t = (VThreadTask *)v_sync_block(sizeof(VThreadTask));
    Value fn;
    fn.tag = 20;
    memset(&fn.u, 0, sizeof(fn.u));
    fn.u.p = (void *)(size_t)bits;
    t->fn = fn;
    h->task = t;
#if defined(_WIN32)
    h->handle = CreateThread(NULL, 0, v_thread_tramp, t, 0, NULL);
    if (!h->handle) v_die(VMSG_THREAD_FAILED);
#else
    if (pthread_create(&h->tid, NULL, v_thread_tramp, t) != 0) v_die(VMSG_THREAD_FAILED);
#endif
    return h;
}

static long long v_thread_join(void *p) {
    VThreadHandle *h = (VThreadHandle *)p;
    if (!h) return 0;
#if defined(_WIN32)
    if (h->handle) {
        WaitForSingleObject(h->handle, V_WAIT_FOREVER);
        CloseHandle(h->handle);
    }
#else
    pthread_join(h->tid, NULL);
#endif
    /* the task block is released by the trampoline once the callable returns */
    v_free(h);
    return 1;
}

static long long v_thread_id(void) {
#if defined(_WIN32)
    return (long long)GetCurrentThreadId();
#else
    return (long long)(size_t)pthread_self();
#endif
}

static void v_thread_sleep(long long ms) {
    if (ms <= 0) return;
#if defined(_WIN32)
    Sleep((unsigned long)ms);
#else
    {
        struct timespec ts;
        ts.tv_sec = (time_t)(ms / 1000);
        ts.tv_nsec = (long)((ms % 1000) * 1000000);
        nanosleep(&ts, NULL);
    }
#endif
}

/* ---- thread-safe allocator ----
 * malloc/free behind the default backend are not guaranteed reentrant, so a
 * program that spawns threads has to switch to a locked allocator first, on the
 * main thread and before the first spawn. The arena backend is left alone on
 * purpose: it is single-thread only and its whole point is being lock-free.
 *
 * The vtable is a function-local static on purpose: the reachability pass treats
 * every file-scope declaration as a root, so a table up here would drag all four
 * helpers into `hello`. */
static long long g_ts_on;

#if defined(_WIN32)
/* The lock block is allocated on first use: 128 bytes of file-scope storage
 * would show up in every binary, even one that never starts a thread. */
static void *g_ts_lock;
static void v_ts_lock(void) {
    EnterCriticalSection(g_ts_lock);
}
static void v_ts_unlock(void) {
    LeaveCriticalSection(g_ts_lock);
}
#else
static pthread_mutex_t g_ts_mutex = PTHREAD_MUTEX_INITIALIZER;
static void v_ts_lock(void) {
    pthread_mutex_lock(&g_ts_mutex);
}
static void v_ts_unlock(void) {
    pthread_mutex_unlock(&g_ts_mutex);
}
#endif

static void *v_ts_alloc(long long size) {
    void *p;
    v_ts_lock();
    p = malloc((size_t)(size > 0 ? size : 1));
    v_ts_unlock();
    if (!p) v_die(VMSG_OOM);
    return p;
}

static void *v_ts_zalloc(long long size) {
    void *p;
    v_ts_lock();
    p = malloc((size_t)(size > 0 ? size : 1));
    if (p) memset(p, 0, (size_t)(size > 0 ? size : 1));
    v_ts_unlock();
    if (!p) v_die(VMSG_OOM);
    return p;
}

static void *v_ts_realloc(void *ptr, long long size) {
    void *p;
    v_ts_lock();
    p = realloc(ptr, (size_t)(size > 0 ? size : 1));
    v_ts_unlock();
    if (!p) v_die(VMSG_OOM);
    return p;
}

static void v_ts_free(void *ptr) {
    if (!ptr) return;
    v_ts_lock();
    free(ptr);
    v_ts_unlock();
}

static void v_use_threadsafe_alloc(void) {
    static VAllocator table;
#if defined(_WIN32)
    if (!g_ts_on) {
        g_ts_lock = v_zalloc(V_SYNC_BOX);
        InitializeCriticalSection(g_ts_lock);
    }
#endif
    table.alloc = v_ts_alloc;
    table.zalloc = v_ts_zalloc;
    table.realloc = v_ts_realloc;
    table.free = v_ts_free;
    g_ts_on = 1;
    g_alloc = &table;
}

static long long v_threadsafe_alloc_on(void) {
    return g_ts_on;
}

/* ------------------------------------------------- clocks and TCP sockets
 * Hosted services need wall/monotonic time and sockets. Windows goes straight
 * to ws2_32 with plain stdcall prototypes because this TCC build ships no
 * winsock headers at all, and the import library is generated from the system
 * DLL (`tcc -impdef ws2_32.dll`). POSIX uses BSD sockets.
 *
 * The FFI layer only moves scalars and NUL-terminated text, so everything here
 * takes and returns numbers or char*; the vlib wrappers turn those into
 * structs and bools. Failures are negative codes so callers can branch instead
 * of dying, and one helper maps a code back to its catalog string.
 */
#if defined(_WIN32)
#define V_STDCALL __attribute__((stdcall))
typedef unsigned long long VNetSocket;
struct sockaddr;
int V_STDCALL WSAStartup(unsigned short ver, void *data);
int V_STDCALL WSACleanup(void);
VNetSocket V_STDCALL socket(int af, int type, int proto);
int V_STDCALL bind(VNetSocket s, const struct sockaddr *addr, int len);
int V_STDCALL listen(VNetSocket s, int backlog);
VNetSocket V_STDCALL accept(VNetSocket s, struct sockaddr *addr, int *len);
int V_STDCALL connect(VNetSocket s, const struct sockaddr *addr, int len);
int V_STDCALL send(VNetSocket s, const char *buf, int len, int flags);
int V_STDCALL recv(VNetSocket s, char *buf, int len, int flags);
int V_STDCALL sendto(VNetSocket s, const char *buf, int len, int flags,
                     const struct sockaddr *to, int tolen);
int V_STDCALL recvfrom(VNetSocket s, char *buf, int len, int flags,
                       struct sockaddr *from, int *fromlen);
int V_STDCALL getsockname(VNetSocket s, struct sockaddr *addr, int *len);
int V_STDCALL getpeername(VNetSocket s, struct sockaddr *addr, int *len);
int V_STDCALL closesocket(VNetSocket s);
int V_STDCALL shutdown(VNetSocket s, int how);
int V_STDCALL setsockopt(VNetSocket s, int level, int name, const char *val, int len);
unsigned long V_STDCALL inet_addr(const char *cp);
struct VHostEnt;
struct VHostEnt *V_STDCALL gethostbyname(const char *name);
void V_STDCALL GetSystemTimeAsFileTime(long long *out);
int V_STDCALL QueryPerformanceCounter(long long *out);
int V_STDCALL QueryPerformanceFrequency(long long *out);
typedef struct VHostEnt {
    char *h_name;
    char **h_aliases;
    short h_addrtype;
    short h_length;
    char **h_addr_list;
} VHostEnt;
#define V_NET_INVALID(s) (((long long)(s)) < 0)
#define V_NET_CLOSE(s) closesocket(s)
typedef int VNetSockLen;
#else
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <sys/time.h>
#include <time.h>
typedef int VNetSocket;
typedef struct hostent VHostEnt;
#define V_NET_INVALID(s) ((s) < 0)
#define V_NET_CLOSE(s) close(s)
typedef socklen_t VNetSockLen;
#endif

/* sockaddr_in is 16 bytes on every target we build for; spelling it out keeps
 * one field-name set for both platforms and lets the socket calls take it after
 * a cast. */
typedef struct VNetAddr {
    short family;
    unsigned short port;
    unsigned int addr;
    char zero[8];
} VNetAddr;

static long long v_time_now_ms(void) {
#if defined(_WIN32)
    long long ft;
    GetSystemTimeAsFileTime(&ft);
    return ft / 10000 - 11644473600000LL;
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (long long)tv.tv_sec * 1000 + (long long)tv.tv_usec / 1000;
#endif
}

static long long v_time_mono_ms(void) {
#if defined(_WIN32)
    static long long freq;
    long long c;
    if (!freq) QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&c);
    if (freq <= 0) return 0;
    return c / (freq / 1000);
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + (long long)ts.tv_nsec / 1000000;
#endif
}

static long long v_time_unix_s(void) {
#if defined(_WIN32)
    return v_time_now_ms() / 1000;
#else
    return (long long)time(NULL);
#endif
}

static void v_time_sleep_ms(long long ms) {
    v_thread_sleep(ms);
}

static long long v_net_init(void) {
#if defined(_WIN32)
    static long long ready;
    char buf[512];
    if (ready) return 0;
    memset(buf, 0, sizeof(buf));
    if (WSAStartup((unsigned short)0x0202, buf) != 0) return -1;
    ready = 1;
#endif
    return 0;
}

static char *v_net_resolve(const char *host) {
    VHostEnt *he;
    unsigned long num;
    if (v_net_init() != 0) return v_strdup("");
    if (!host || !*host) return v_strdup("127.0.0.1");
    num = inet_addr(host);
    if (num != 0xFFFFFFFFUL) return v_strdup(host);
    he = gethostbyname(host);
    if (!he || !he->h_addr_list || !he->h_addr_list[0]) return v_strdup("");
    {
        unsigned char *b = (unsigned char *)he->h_addr_list[0];
        char tmp[32];
        sprintf(tmp, "%u.%u.%u.%u", (unsigned int)b[0], (unsigned int)b[1],
                (unsigned int)b[2], (unsigned int)b[3]);
        return v_strdup(tmp);
    }
}

static int v_net_fill(VNetAddr *a, const char *ip, long long port) {
    unsigned long num;
    memset(a, 0, sizeof(*a));
    a->family = 2;
    a->port = (unsigned short)(((port & 0xFF) << 8) | ((port >> 8) & 0xFF));
    num = inet_addr(ip);
    if (num == 0xFFFFFFFFUL) return -1;
    a->addr = (unsigned int)num;
    return 0;
}

static long long v_net_tcp_listen(const char *host, long long port, long long backlog) {
    VNetAddr a;
    VNetSocket s;
    char *ip;
    if (v_net_init() != 0) return -1;
    ip = v_net_resolve(host);
    if (!ip || !*ip) { if (ip) v_free(ip); return -9; }
    if (v_net_fill(&a, ip, port) != 0) { v_free(ip); return -9; }
    v_free(ip);
    s = socket(2, 1, 0);
    if (V_NET_INVALID(s)) return -2;
#ifndef _WIN32
    { int reuse = 1;
      setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&reuse, (int)sizeof(reuse)); }
#endif
    if (bind(s, (const struct sockaddr *)&a, (int)sizeof(a)) != 0) { V_NET_CLOSE(s); return -3; }
    if (listen(s, (int)backlog) != 0) { V_NET_CLOSE(s); return -4; }
    return (long long)s;
}

static long long v_net_tcp_accept(long long ls) {
    VNetSocket s;
    if (ls <= 0) return -10;
    s = accept((VNetSocket)ls, NULL, NULL);
    if (V_NET_INVALID(s)) return -5;
    return (long long)s;
}

static char *v_net_tcp_peer(long long h) {
    VNetAddr a;
    VNetSockLen len;
    char tmp[96];
    const unsigned char *b;
    if (h <= 0) return v_strdup("");
    memset(&a, 0, sizeof(a));
    len = (VNetSockLen)sizeof(a);
    if (getpeername((VNetSocket)h, (struct sockaddr *)&a, &len) != 0) return v_strdup("");
    b = (const unsigned char *)&a.addr;
    sprintf(tmp, "%u.%u.%u.%u:%u", (unsigned int)b[0], (unsigned int)b[1],
            (unsigned int)b[2], (unsigned int)b[3],
            (unsigned int)(((a.port & 0xFF) << 8) | ((a.port >> 8) & 0xFF)));
    return v_strdup(tmp);
}

static long long v_net_tcp_connect(const char *host, long long port) {
    VNetAddr a;
    VNetSocket s;
    char *ip;
    if (v_net_init() != 0) return -1;
    ip = v_net_resolve(host);
    if (!ip || !*ip) { if (ip) v_free(ip); return -9; }
    if (v_net_fill(&a, ip, port) != 0) { v_free(ip); return -9; }
    v_free(ip);
    s = socket(2, 1, 0);
    if (V_NET_INVALID(s)) return -2;
    if (connect(s, (const struct sockaddr *)&a, (int)sizeof(a)) != 0) { V_NET_CLOSE(s); return -6; }
    return (long long)s;
}

static long long v_net_send(long long h, const char *text) {
    long long off = 0;
    long long len;
    long long n;
    if (h <= 0) return -10;
    len = (long long)strlen(text ? text : "");
    while (off < len) {
        n = (long long)send((VNetSocket)h, text + off, (int)(len - off), 0);
        if (n <= 0) return -7;
        off += n;
    }
    return off;
}

/* 读一行：临时缓冲用 malloc/free（不占 V 堆），返回值按实际长度复制成 V 字符串。
   以前把 max+1 的缓冲直接当返回串，一个 HTTP 头 9 行就是 9*4 KiB 常驻——无 GC 的
   运行时里等于每请求泄漏 36 KiB。 */
static char *v_net_recv_line(long long h, long long max) {
    char *buf;
    char *out;
    long long n = 0;
    long long r;
    if (h <= 0) return v_strdup("");
    if (max <= 0 || max > 65536) max = 4096;
    buf = (char *)malloc((size_t)(max + 1));
    if (!buf) return v_strdup("");
    for (;;) {
        if (n >= max) break;
        r = (long long)recv((VNetSocket)h, buf + n, 1, 0);
        if (r <= 0) break;
        if (buf[n] == '\n') break;
        n++;
    }
    if (n > 0 && buf[n - 1] == '\r') n--;
    out = v_strdup_len(buf, n);
    free(buf);
    return out;
}

/* 读一段：同上，返回值只按真正收到的字节数分配。 */
static char *v_net_recv_upto(long long h, long long max) {
    char *buf;
    char *out;
    long long r;
    if (h <= 0) return v_strdup("");
    if (max <= 0 || max > 65536) max = 4096;
    buf = (char *)malloc((size_t)(max + 1));
    if (!buf) return v_strdup("");
    r = (long long)recv((VNetSocket)h, buf, (int)max, 0);
    if (r < 0) r = 0;
    out = v_strdup_len(buf, r);
    free(buf);
    return out;
}

static long long v_net_sock_timeout(VNetSocket s, long long ms) {
    long long use = ms > 0 ? ms : 1;
#if defined(_WIN32)
    {
        unsigned int v = (unsigned int)use;
        if (setsockopt(s, 0xFFFF, 0x1006, (const char *)&v, (int)sizeof(v)) != 0) return -11;
        return 1;
    }
#else
    {
        struct timeval tv;
        tv.tv_sec = (long)(use / 1000);
        tv.tv_usec = (long)((use % 1000) * 1000);
        if (setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (const char *)&tv, (int)sizeof(tv)) != 0) return -11;
        return 1;
    }
#endif
}

static long long v_net_timeout(long long h, long long ms) {
    if (h <= 0) return -10;
    return v_net_sock_timeout((VNetSocket)h, ms);
}

static void v_net_close(long long h) {
    if (h <= 0) return;
#if defined(_WIN32)
    shutdown((VNetSocket)h, 2);
#else
    shutdown((int)h, SHUT_RDWR);
#endif
    V_NET_CLOSE((VNetSocket)h);
}

/* ------------------------------------------------- UDP
 * A datagram socket has no connection state, but the sender of the last
 * datagram still has to be remembered for peer().  The bind helper therefore
 * hands back a pointer to a small record (as an i64, the same way arena and
 * channel handles travel through the FFI) instead of the bare socket.
 *
 * One record per socket also means the peer fields are only meaningful for the
 * thread that just called the receive helper; treat a socket as owned by one
 * reader.
 *
 * Note for this file: the trimming pass treats every identifier in an unnamed
 * chunk (comments included) as a reachability root, so comments outside a
 * function body must not spell helper names -- writing one here would drag the
 * whole socket section into programs that never open a socket.
 */
typedef struct VUdp {
    VNetSocket s;
    char peer_ip[64];
    unsigned short peer_port;
} VUdp;

static long long v_net_udp_bind(const char *host, long long port) {
    VNetAddr a;
    VNetSocket s;
    VUdp *u;
    char *ip;
    if (v_net_init() != 0) return -1;
    ip = v_net_resolve(host);
    if (!ip || !*ip) { if (ip) v_free(ip); return -9; }
    if (v_net_fill(&a, ip, port) != 0) { v_free(ip); return -9; }
    v_free(ip);
    s = socket(2, 2, 0);
    if (V_NET_INVALID(s)) return -2;
#ifndef _WIN32
    { int reuse = 1;
      setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&reuse, (int)sizeof(reuse)); }
#endif
    if (bind(s, (const struct sockaddr *)&a, (int)sizeof(a)) != 0) { V_NET_CLOSE(s); return -3; }
    u = (VUdp *)v_alloc(sizeof(VUdp));
    memset(u, 0, sizeof(VUdp));
    u->s = s;
    return (long long)u;
}

static long long v_net_udp_port(long long h) {
    VNetAddr a;
    VNetSockLen len;
    if (h <= 0) return -10;
    memset(&a, 0, sizeof(a));
    len = (VNetSockLen)sizeof(a);
    if (getsockname(((VUdp *)h)->s, (struct sockaddr *)&a, &len) != 0) return -3;
    return (long long)(((a.port & 0xFF) << 8) | ((a.port >> 8) & 0xFF));
}

static long long v_net_udp_send_to(long long h, const char *text, const char *host, long long port) {
    VUdp *u;
    VNetAddr a;
    char *ip;
    long long len;
    if (h <= 0) return -10;
    if (v_net_init() != 0) return -1;
    ip = v_net_resolve(host);
    if (!ip || !*ip) { if (ip) v_free(ip); return -9; }
    if (v_net_fill(&a, ip, port) != 0) { v_free(ip); return -9; }
    v_free(ip);
    u = (VUdp *)h;
    len = (long long)strlen(text ? text : "");
    if ((long long)sendto(u->s, text ? text : "", (int)len, 0,
                          (const struct sockaddr *)&a, (int)sizeof(a)) != len) return -7;
    return len;
}

static char *v_net_udp_recv_from(long long h, long long max) {
    VUdp *u;
    VNetAddr from;
    VNetSockLen fl;
    unsigned char *b;
    char *buf;
    char *tmp;
    long long r;
    if (h <= 0) return v_strdup("");
    if (max <= 0 || max > 65536) max = 4096;
    u = (VUdp *)h;
    buf = (char *)v_alloc(max + 1);
    memset(buf, 0, (size_t)(max + 1));
    /* Receive into a full-size staging buffer and then shorten: a caller buffer
     * smaller than the datagram would make Windows drop the packet and report
     * an error while POSIX just truncates, so neither outcome is portable.
     * Reading everything and keeping the prefix gives the same answer on both,
     * and the dropped tail is the caller's business. */
    tmp = (char *)v_alloc(65536);
    memset(tmp, 0, 65536);
    memset(&from, 0, sizeof(from));
    fl = (VNetSockLen)sizeof(from);
    r = (long long)recvfrom(u->s, tmp, 65535, 0, (struct sockaddr *)&from, &fl);
    if (r < 0) r = 0;
    if (r > max) r = max;
    memcpy(buf, tmp, (size_t)r);
    buf[r] = 0;
    v_free(tmp);
    b = (unsigned char *)&from.addr;
    sprintf(u->peer_ip, "%u.%u.%u.%u", (unsigned int)b[0], (unsigned int)b[1],
            (unsigned int)b[2], (unsigned int)b[3]);
    u->peer_port = (unsigned short)(((from.port & 0xFF) << 8) | ((from.port >> 8) & 0xFF));
    return buf;
}

static char *v_net_udp_peer(long long h) {
    char tmp[96];
    if (h <= 0) return v_strdup("");
    sprintf(tmp, "%s:%u", ((VUdp *)h)->peer_ip, (unsigned int)((VUdp *)h)->peer_port);
    return v_strdup(tmp);
}

static long long v_net_udp_timeout(long long h, long long ms) {
    if (h <= 0) return -10;
    return v_net_sock_timeout(((VUdp *)h)->s, ms);
}

static void v_net_udp_close(long long h) {
    if (h <= 0) return;
    V_NET_CLOSE(((VUdp *)h)->s);
    v_free((VUdp *)h);
}

static char *v_net_error(long long code) {
    if (code == -1) return v_strdup(VMSG_NET_INIT);
    if (code == -2) return v_strdup(VMSG_NET_SOCKET);
    if (code == -3) return v_strdup(VMSG_NET_BIND);
    if (code == -4) return v_strdup(VMSG_NET_LISTEN);
    if (code == -5) return v_strdup(VMSG_NET_ACCEPT);
    if (code == -6) return v_strdup(VMSG_NET_CONNECT);
    if (code == -7) return v_strdup(VMSG_NET_SEND);
    if (code == -8) return v_strdup(VMSG_NET_RECV);
    if (code == -9) return v_strdup(VMSG_NET_RESOLVE);
    if (code == -10) return v_strdup(VMSG_NET_CLOSED);
    if (code == -11) return v_strdup(VMSG_NET_SOCKET);
    return v_strdup(VMSG_NET_SOCKET);
}

/* ------------------------------------------------- channels
 * A channel is a bounded ring of 64-bit payloads behind one mutex and one
 * condition variable. Payloads are raw bits because the FFI only moves scalars:
 * vlib passes integers, and pointers ride along as their numeric value. There
 * is no unbuffered rendezvous mode -- capacity must be at least one -- and a
 * closed channel rejects sends while letting buffered values drain.
 *
 * Every wait sits in a `while (!predicate)` loop because the Windows condition
 * shim can wake a waiter spuriously. Every wake-up is a broadcast: senders wait
 * for space and receivers wait for items on the same condition, so a plain
 * signal could be consumed by a waiter on the other side and the intended
 * thread would sleep forever (observed as an intermittent hang with four
 * producers on a capacity-1 channel). */
typedef struct VChan {
    void *lock;
    void *cond;
    long long *buf;
    long long cap;
    long long len;
    long long head;
    long long closed;
    long long last;
} VChan;

static void *v_chan_new(long long cap) {
    VChan *c;
    if (cap < 1) v_die(VMSG_CHAN_CAPACITY);
    c = (VChan *)v_sync_block(sizeof(VChan));
    c->lock = v_mutex_new();
    c->cond = v_cond_new();
    c->cap = cap;
    c->buf = (long long *)v_alloc(cap * (long long)sizeof(long long));
    return c;
}

static long long v_chan_send(void *h, long long bits) {
    VChan *c = (VChan *)h;
    if (!c) return -1;
    v_mutex_lock(c->lock);
    while (c->len >= c->cap && !c->closed) v_cond_wait(c->cond, c->lock);
    if (c->closed) { v_mutex_unlock(c->lock); return -1; }
    c->buf[(c->head + c->len) % c->cap] = bits;
    c->len++;
    v_cond_broadcast(c->cond);
    v_mutex_unlock(c->lock);
    return 1;
}

static long long v_chan_try_send(void *h, long long bits) {
    VChan *c = (VChan *)h;
    if (!c) return -1;
    v_mutex_lock(c->lock);
    if (c->closed || c->len >= c->cap) { v_mutex_unlock(c->lock); return 0; }
    c->buf[(c->head + c->len) % c->cap] = bits;
    c->len++;
    v_cond_broadcast(c->cond);
    v_mutex_unlock(c->lock);
    return 1;
}

static long long v_chan_recv(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return 0;
    v_mutex_lock(c->lock);
    while (c->len == 0 && !c->closed) v_cond_wait(c->cond, c->lock);
    if (c->len == 0) { v_mutex_unlock(c->lock); return 0; }
    c->last = c->buf[c->head];
    c->head = (c->head + 1) % c->cap;
    c->len--;
    v_cond_broadcast(c->cond);
    v_mutex_unlock(c->lock);
    return 1;
}

static long long v_chan_try_recv(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return 0;
    v_mutex_lock(c->lock);
    if (c->len == 0) { v_mutex_unlock(c->lock); return 0; }
    c->last = c->buf[c->head];
    c->head = (c->head + 1) % c->cap;
    c->len--;
    v_cond_broadcast(c->cond);
    v_mutex_unlock(c->lock);
    return 1;
}

static long long v_chan_last(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return 0;
    return c->last;
}

static long long v_chan_len(void *h) {
    VChan *c = (VChan *)h;
    long long n;
    if (!c) return 0;
    v_mutex_lock(c->lock);
    n = c->len;
    v_mutex_unlock(c->lock);
    return n;
}

static long long v_chan_is_closed(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return 1;
    return c->closed;
}

static void v_chan_close(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return;
    v_mutex_lock(c->lock);
    c->closed = 1;
    v_cond_broadcast(c->cond);
    v_mutex_unlock(c->lock);
}

static void v_chan_free(void *h) {
    VChan *c = (VChan *)h;
    if (!c) return;
    v_mutex_free(c->lock);
    v_cond_free(c->cond);
    v_free(c->buf);
    v_free(c);
}

/* --------------------------------------- dynamic libraries and SQLite
 * The runtime can pull a shared library in at run time. That is what keeps an
 * optional dependency optional: a program that never calls these functions
 * carries no import for them -- the trimmer drops the unreachable ones -- and a
 * program that does call them gets a handle it can probe instead of a hard link
 * dependency. Windows goes through the kernel32 loader, POSIX through libdl.
 *
 * The SQLite wrapper below is the first user of that loader and stays small:
 * open a database, run statements, read one integer or one text value from the
 * first row of a query. Multi-row cursors, blobs and bound parameters are not
 * exposed yet. */

#if defined(_WIN32)
void *__stdcall LoadLibraryA(const char *name);
void *__stdcall GetProcAddress(void *lib, const char *name);
int __stdcall FreeLibrary(void *lib);

static void *v_dyn_open(const char *name) {
    return LoadLibraryA(name);
}

static void *v_dyn_sym(void *lib, const char *name) {
    if (!lib) return NULL;
    return GetProcAddress(lib, name);
}

static void v_dyn_close(void *lib) {
    if (lib) FreeLibrary(lib);
}
#else
#include <dlfcn.h>

static void *v_dyn_open(const char *name) {
    return dlopen(name, RTLD_LAZY);
}

static void *v_dyn_sym(void *lib, const char *name) {
    if (!lib) return NULL;
    return dlsym(lib, name);
}

static void v_dyn_close(void *lib) {
    if (lib) dlclose(lib);
}
#endif

/* Error codes: -1 no library, -2 library without the needed entry points,
 * -3 the database refused to open, -4 a statement failed to prepare. */
typedef struct VDb {
    void *lib;
    void *db;
    int (*fn_init)(void);
    int (*fn_open)(const char *, void **);
    int (*fn_close)(void *);
    int (*fn_prepare)(void *, const char *, int, void **, void **);
    int (*fn_step)(void *);
    int (*fn_finalize)(void *);
    int (*fn_col_int)(void *, int);
    const unsigned char *(*fn_col_text)(void *, int);
    int (*fn_col_type)(void *, int);
    long long (*fn_col_int64)(void *, int);
    int (*fn_col_count)(void *);
    int (*fn_bind_text)(void *, int, const char *, int, void (*)(void *));
    int (*fn_bind_int64)(void *, int, long long);
    int (*fn_bind_null)(void *, int);
    int (*fn_reset)(void *);
    int (*fn_clear_bindings)(void *);
    int (*fn_changes)(void *);
    long long (*fn_last_id)(void *);
    const char *(*fn_errmsg)(void *);
    long long err;
    long long row;
} VDb;

/* vlib/sqlite spells the default library name as "sqlite3.dll" because that is
 * the Windows file name and the project started there.  On POSIX the same
 * library is libsqlite3.so.0, so loading the bare default name would fail on a
 * machine that does have sqlite3 installed.  Translate only the default name:
 * a caller that passes anything else (a path, a versioned soname, an explicit
 * name) means it literally, on both platforms. */
static int v_sqlite_default_name(const char *name) {
    return name != NULL && strcmp(name, "sqlite3.dll") == 0;
}

static void *v_dyn_open_sqlite(const char *name) {
    void *lib = v_dyn_open(name);
#if !defined(_WIN32)
    if (!lib && v_sqlite_default_name(name)) {
        static const char *const alts[] = {
            "libsqlite3.so.0", "libsqlite3.so", "libsqlite3.dylib"
        };
        size_t i;
        for (i = 0; i < sizeof(alts) / sizeof(alts[0]) && !lib; i++) {
            lib = v_dyn_open(alts[i]);
        }
    }
#endif
    return lib;
}

static void *v_sqlite_open(const char *lib_name, const char *path) {
    VDb *d = (VDb *)v_zalloc(sizeof(VDb));
    d->lib = v_dyn_open_sqlite(lib_name);
    if (!d->lib) {
        d->err = -1;
        return d;
    }
    d->fn_init = (int (*)(void))v_dyn_sym(d->lib, "sqlite3_initialize");
    d->fn_open = (int (*)(const char *, void **))v_dyn_sym(d->lib, "sqlite3_open");
    d->fn_close = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_close");
    d->fn_prepare = (int (*)(void *, const char *, int, void **, void **))v_dyn_sym(d->lib, "sqlite3_prepare_v2");
    d->fn_step = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_step");
    d->fn_finalize = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_finalize");
    d->fn_col_int = (int (*)(void *, int))v_dyn_sym(d->lib, "sqlite3_column_int");
    d->fn_col_text = (const unsigned char *(*)(void *, int))v_dyn_sym(d->lib, "sqlite3_column_text");
    d->fn_col_type = (int (*)(void *, int))v_dyn_sym(d->lib, "sqlite3_column_type");
    d->fn_col_int64 = (long long (*)(void *, int))v_dyn_sym(d->lib, "sqlite3_column_int64");
    d->fn_col_count = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_column_count");
    d->fn_bind_text = (int (*)(void *, int, const char *, int, void (*)(void *)))
        v_dyn_sym(d->lib, "sqlite3_bind_text");
    d->fn_bind_int64 = (int (*)(void *, int, long long))v_dyn_sym(d->lib, "sqlite3_bind_int64");
    d->fn_bind_null = (int (*)(void *, int))v_dyn_sym(d->lib, "sqlite3_bind_null");
    d->fn_reset = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_reset");
    d->fn_clear_bindings = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_clear_bindings");
    d->fn_changes = (int (*)(void *))v_dyn_sym(d->lib, "sqlite3_changes");
    d->fn_last_id = (long long (*)(void *))v_dyn_sym(d->lib, "sqlite3_last_insert_rowid");
    d->fn_errmsg = (const char *(*)(void *))v_dyn_sym(d->lib, "sqlite3_errmsg");
    if (!d->fn_open || !d->fn_close || !d->fn_prepare || !d->fn_step ||
        !d->fn_finalize || !d->fn_col_int || !d->fn_col_text || !d->fn_errmsg) {
        v_dyn_close(d->lib);
        d->lib = NULL;
        d->err = -2;
        return d;
    }
    /* Some builds (CPython's bundled one, for instance) are compiled with
     * SQLITE_OMIT_AUTOINIT: the first open then dereferences an uninitialised
     * global and crashes. Initialising first is harmless for builds that would
     * have done it themselves, and the symbol is optional because older
     * libraries export open directly. */
    if (d->fn_init) d->fn_init();
    if (d->fn_open(path, &d->db) != 0 || !d->db) {
        d->db = NULL;
        d->err = -3;
    }
    return d;
}

static long long v_sqlite_ok(void *h) {
    VDb *d = (VDb *)h;
    return (d && d->db) ? 1 : 0;
}

static void *v_sqlite_stmt(VDb *d, const char *sql) {
    void *st = NULL;
    if (!d || !d->db) return NULL;
    if (d->fn_prepare(d->db, sql, -1, &st, NULL) != 0 || !st) {
        if (st) d->fn_finalize(st);
        d->err = -4;
        return NULL;
    }
    return st;
}

static long long v_sqlite_exec(void *h, const char *sql) {
    VDb *d = (VDb *)h;
    void *st = v_sqlite_stmt(d, sql);
    long long rc;
    if (!st) return 0;
    do {
        rc = d->fn_step(st);
    } while (rc == 100);
    d->fn_finalize(st);
    return rc == 101 ? 1 : 0;
}

static long long v_sqlite_query_int(void *h, const char *sql) {
    VDb *d = (VDb *)h;
    void *st = v_sqlite_stmt(d, sql);
    long long rc;
    long long v = 0;
    d->row = 0;
    if (!st) return 0;
    rc = d->fn_step(st);
    if (rc == 100) {
        v = d->fn_col_int(st, 0);
        d->row = 1;
    }
    d->fn_finalize(st);
    return v;
}

static char *v_sqlite_query_text(void *h, const char *sql) {
    VDb *d = (VDb *)h;
    void *st = v_sqlite_stmt(d, sql);
    long long rc;
    char *out = NULL;
    d->row = 0;
    if (!st) return v_strdup("");
    rc = d->fn_step(st);
    if (rc == 100) {
        const unsigned char *p = d->fn_col_text(st, 0);
        out = v_strdup(p ? (const char *)p : "");
        d->row = 1;
    }
    d->fn_finalize(st);
    return out ? out : v_strdup("");
}

static long long v_sqlite_has_row(void *h) {
    VDb *d = (VDb *)h;
    return d ? d->row : 0;
}

static char *v_sqlite_error(void *h) {
    VDb *d = (VDb *)h;
    if (!d) return v_strdup(VMSG_SQLITE_OPEN);
    if (d->err == -1) return v_strdup(VMSG_SQLITE_OPEN);
    if (d->err == -2) return v_strdup(VMSG_SQLITE_LINK);
    if (d->db && d->fn_errmsg) {
        const char *m = d->fn_errmsg(d->db);
        if (m && m[0]) return v_strdup(m);
    }
    if (d->err == -3) return v_strdup(VMSG_SQLITE_OPEN);
    if (d->err == -4) return v_strdup(VMSG_SQLITE_PREPARE);
    return v_strdup(VMSG_SQLITE_STEP);
}

static void v_sqlite_close(void *h) {
    VDb *d = (VDb *)h;
    if (!d) return;
    if (d->db && d->fn_close) d->fn_close(d->db);
    if (d->lib) v_dyn_close(d->lib);
    v_free(d);
}

/* ---- prepared statements (ORM layer, P5 item 5) -----------------------
 * A statement is its own handle so several cursors can be open at once, and
 * values travel through sqlite3_bind_* instead of being pasted into SQL.
 * Bind indexes are 1-based (SQLite's convention for parameters), column
 * indexes are 0-based. VStmt remembers the VDb so the cached entry points
 * stay reachable after prepare returns. */

typedef struct VStmt {
    void *st;
    VDb *d;
} VStmt;

static void *v_sqlite_prepare(void *h, const char *sql) {
    VDb *d = (VDb *)h;
    VStmt *s;
    if (!d || !d->db) return NULL;
    s = (VStmt *)v_zalloc(sizeof(VStmt));
    s->d = d;
    if (d->fn_prepare(d->db, sql, -1, &s->st, NULL) != 0 || !s->st) {
        if (s->st) d->fn_finalize(s->st);
        d->err = -4;
        v_free(s);
        return NULL;
    }
    return s;
}

/* SQLITE_TRANSIENT tells SQLite to copy the text, so the V string can die. */
static long long v_sqlite_bind_text(void *h, long long i, const char *text) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_bind_text) return 0;
    return s->d->fn_bind_text(s->st, (int)i, text, text ? -1 : 0,
                             (void (*)(void *))-1) == 0 ? 1 : 0;
}

static long long v_sqlite_bind_int(void *h, long long i, long long v) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_bind_int64) return 0;
    return s->d->fn_bind_int64(s->st, (int)i, v) == 0 ? 1 : 0;
}

static long long v_sqlite_bind_null(void *h, long long i) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_bind_null) return 0;
    return s->d->fn_bind_null(s->st, (int)i) == 0 ? 1 : 0;
}

static long long v_sqlite_step(void *h) {
    VStmt *s = (VStmt *)h;
    if (!s) return -1;
    return (long long)s->d->fn_step(s->st);
}

static long long v_sqlite_stmt_reset(void *h) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_reset) return 0;
    if (s->d->fn_clear_bindings) s->d->fn_clear_bindings(s->st);
    return (long long)s->d->fn_reset(s->st);
}

static long long v_sqlite_col_count(void *h) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_col_count) return 0;
    return (long long)s->d->fn_col_count(s->st);
}

static long long v_sqlite_col_type(void *h, long long i) {
    VStmt *s = (VStmt *)h;
    if (!s || !s->d->fn_col_type) return 0;
    return (long long)s->d->fn_col_type(s->st, (int)i);
}

static long long v_sqlite_col_int64(void *h, long long i) {
    VStmt *s = (VStmt *)h;
    if (!s) return 0;
    if (s->d->fn_col_int64) return s->d->fn_col_int64(s->st, (int)i);
    return (long long)s->d->fn_col_int(s->st, (int)i);
}

static char *v_sqlite_col_text(void *h, long long i) {
    VStmt *s = (VStmt *)h;
    const unsigned char *p;
    if (!s) return v_strdup("");
    p = s->d->fn_col_text(s->st, (int)i);
    return v_strdup(p ? (const char *)p : "");
}

static void v_sqlite_finalize(void *h) {
    VStmt *s = (VStmt *)h;
    if (!s) return;
    if (s->st && s->d->fn_finalize) s->d->fn_finalize(s->st);
    v_free(s);
}

static long long v_sqlite_changes(void *h) {
    VDb *d = (VDb *)h;
    if (!d || !d->fn_changes) return 0;
    return (long long)d->fn_changes(d->db);
}

static long long v_sqlite_last_id(void *h) {
    VDb *d = (VDb *)h;
    if (!d || !d->fn_last_id) return 0;
    return d->fn_last_id(d->db);
}

/* ------------------------------------------------------------------ utf8 text
 * One code point in, one owned NUL-terminated block out. Surrogates and values
 * past U+10FFFF collapse to U+FFFD, so callers never emit broken UTF-8. */
static char *v_str_from_cp(long long cp) {
    char *out;
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
    out = (char *)v_alloc(5);
    if (cp < 0x80) {
        out[0] = (char)cp;
        out[1] = 0;
    } else if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        out[2] = 0;
    } else if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        out[3] = 0;
    } else {
        out[0] = (char)(0xF0 | (cp >> 18));
        out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[3] = (char)(0x80 | (cp & 0x3F));
        out[4] = 0;
    }
    return out;
}

/* ------------------------------------------------------- sha256 & hmac
 * Digest and keyed digest live here rather than in the library written in the
 * language itself: the subset has no bitwise operators at all, so the round
 * function cannot be expressed in it.  Everything is one-shot over a C string,
 * which means a body cannot carry a NUL byte; keys longer than one block are
 * hashed down first, as the keyed-digest spec requires. */

typedef struct {
    unsigned int h[8];
    unsigned long long total;
    unsigned char buf[64];
    unsigned int used;
} VHash;

static unsigned int v_hash_rotr(unsigned int x, int n) {
    return (x >> n) | (x << (32 - n));
}

static void v_hash_block(VHash *s, const unsigned char *p) {
    static const unsigned int k[64] = {
        0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u,
        0x923f82a4u, 0xab1c5ed5u, 0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
        0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u, 0xe49b69c1u, 0xefbe4786u,
        0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
        0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u,
        0x06ca6351u, 0x14292967u, 0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
        0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u, 0xa2bfe8a1u, 0xa81a664bu,
        0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
        0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au,
        0x5b9cca4fu, 0x682e6ff3u, 0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
        0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
    };
    unsigned int w[64];
    unsigned int a, b, c, d, e, f, g, hh, t1, t2, s0, s1, ch, maj;
    int i;
    for (i = 0; i < 16; i++) {
        w[i] = ((unsigned int)p[i * 4] << 24) | ((unsigned int)p[i * 4 + 1] << 16) |
               ((unsigned int)p[i * 4 + 2] << 8) | (unsigned int)p[i * 4 + 3];
    }
    for (i = 16; i < 64; i++) {
        s0 = v_hash_rotr(w[i - 15], 7) ^ v_hash_rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        s1 = v_hash_rotr(w[i - 2], 17) ^ v_hash_rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    a = s->h[0]; b = s->h[1]; c = s->h[2]; d = s->h[3];
    e = s->h[4]; f = s->h[5]; g = s->h[6]; hh = s->h[7];
    for (i = 0; i < 64; i++) {
        s1 = v_hash_rotr(e, 6) ^ v_hash_rotr(e, 11) ^ v_hash_rotr(e, 25);
        ch = (e & f) ^ ((~e) & g);
        t1 = hh + s1 + ch + k[i] + w[i];
        s0 = v_hash_rotr(a, 2) ^ v_hash_rotr(a, 13) ^ v_hash_rotr(a, 22);
        maj = (a & b) ^ (a & c) ^ (b & c);
        t2 = s0 + maj;
        hh = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    s->h[0] += a; s->h[1] += b; s->h[2] += c; s->h[3] += d;
    s->h[4] += e; s->h[5] += f; s->h[6] += g; s->h[7] += hh;
}

static void v_hash_init(VHash *s) {
    s->h[0] = 0x6a09e667u; s->h[1] = 0xbb67ae85u; s->h[2] = 0x3c6ef372u; s->h[3] = 0xa54ff53au;
    s->h[4] = 0x510e527fu; s->h[5] = 0x9b05688cu; s->h[6] = 0x1f83d9abu; s->h[7] = 0x5be0cd19u;
    s->total = 0;
    s->used = 0;
}

static void v_hash_update(VHash *s, const unsigned char *p, long long n) {
    long long i = 0;
    if (n < 0) n = 0;
    s->total += (unsigned long long)n;
    while (i < n) {
        unsigned int room = 64 - s->used;
        long long take = (n - i) < (long long)room ? (n - i) : (long long)room;
        memcpy(s->buf + s->used, p + i, (size_t)take);
        s->used += (unsigned int)take;
        i += take;
        if (s->used == 64) {
            v_hash_block(s, s->buf);
            s->used = 0;
        }
    }
}

static void v_hash_final(VHash *s, unsigned char out[32]) {
    unsigned long long bits = s->total * 8ULL;
    unsigned char one = 0x80;
    unsigned char zero = 0;
    unsigned char lenb[8];
    int i;
    v_hash_update(s, &one, 1);
    while (s->used != 56) v_hash_update(s, &zero, 1);
    for (i = 0; i < 8; i++) lenb[i] = (unsigned char)((bits >> (56 - 8 * i)) & 0xFF);
    v_hash_update(s, lenb, 8);
    for (i = 0; i < 8; i++) {
        out[i * 4] = (unsigned char)((s->h[i] >> 24) & 0xFF);
        out[i * 4 + 1] = (unsigned char)((s->h[i] >> 16) & 0xFF);
        out[i * 4 + 2] = (unsigned char)((s->h[i] >> 8) & 0xFF);
        out[i * 4 + 3] = (unsigned char)(s->h[i] & 0xFF);
    }
}

static char *v_hash_hex(const unsigned char *digest, long long nbytes) {
    static const char *digits = "0123456789abcdef";
    char *out = (char *)v_alloc(nbytes * 2 + 1);
    long long i;
    for (i = 0; i < nbytes; i++) {
        out[i * 2] = digits[(digest[i] >> 4) & 0xF];
        out[i * 2 + 1] = digits[digest[i] & 0xF];
    }
    out[nbytes * 2] = 0;
    return out;
}

static void v_hash_str(VHash *s, const char *text) {
    const char *t = text ? text : "";
    v_hash_update(s, (const unsigned char *)t, (long long)strlen(t));
}

static char *v_sha256_hex(const char *text) {
    VHash s;
    unsigned char digest[32];
    v_hash_init(&s);
    v_hash_str(&s, text);
    v_hash_final(&s, digest);
    return v_hash_hex(digest, 32);
}

/* 文件内容摘要：二进制安全，读不到文件返回空串。构建缓存靠它给源码、
   模块目录和可执行文件做指纹（`read_file` 走 C 字符串，遇 NUL 会截断）。 */
char *v_ffi_file_sha256(const char *path) {
    FILE *f = fopen(path, "rb");
    unsigned char buf[65536];
    unsigned char digest[32];
    VHash s;
    size_t n;
    if (!f) {
        char *empty = (char *)v_alloc(1);
        if (!empty) v_die(VMSG_OOM);
        empty[0] = 0;
        return empty;
    }
    v_hash_init(&s);
    while ((n = fread(buf, 1, sizeof buf, f)) > 0) {
        v_hash_update(&s, buf, (long long)n);
    }
    fclose(f);
    v_hash_final(&s, digest);
    return v_hash_hex(digest, 32);
}

static char *v_hmac_sha256_hex(const char *key, const char *text) {
    unsigned char block[64];
    unsigned char inner[64];
    unsigned char outer[64];
    unsigned char digest[32];
    VHash s;
    const char *k = key ? key : "";
    long long klen = (long long)strlen(k);
    int i;
    memset(block, 0, sizeof block);
    if (klen > 64) {
        v_hash_init(&s);
        v_hash_update(&s, (const unsigned char *)k, klen);
        v_hash_final(&s, digest);
        memcpy(block, digest, 32);
    } else {
        memcpy(block, k, (size_t)klen);
    }
    for (i = 0; i < 64; i++) {
        inner[i] = (unsigned char)(block[i] ^ 0x36);
        outer[i] = (unsigned char)(block[i] ^ 0x5C);
    }
    v_hash_init(&s);
    v_hash_update(&s, inner, 64);
    v_hash_str(&s, text);
    v_hash_final(&s, digest);
    v_hash_init(&s);
    v_hash_update(&s, outer, 64);
    v_hash_update(&s, digest, 32);
    v_hash_final(&s, digest);
    return v_hash_hex(digest, 32);
}

/* Random bytes, as lowercase hex.  The system source is preferred (bcrypt on
 * Windows, /dev/urandom elsewhere); if it cannot be reached the fallback only
 * mixes the clock and a static counter, which is good enough to keep values
 * distinct but is not suitable for secrets. */
static char *v_random_hex(long long n) {
    unsigned char *raw;
    char *out;
    long long i;
    int have = 0;
    if (n < 0) n = 0;
    if (n > 4096) n = 4096;
    raw = (unsigned char *)v_alloc(n + 1);
    memset(raw, 0, (size_t)(n + 1));
#if defined(_WIN32)
    if (n > 0) {
        void *lib = v_dyn_open("bcrypt.dll");
        if (lib) {
            typedef long(__stdcall * VGenRandom)(void *, unsigned char *, unsigned long, unsigned long);
            VGenRandom fn = (VGenRandom)v_dyn_sym(lib, "BCryptGenRandom");
            if (fn && fn(NULL, raw, (unsigned long)n, 2UL) == 0) have = 1;
            v_dyn_close(lib);
        }
    }
#else
    if (n > 0) {
        FILE *f = fopen("/dev/urandom", "rb");
        if (f) {
            if ((long long)fread(raw, 1, (size_t)n, f) == n) have = 1;
            fclose(f);
        }
    }
#endif
    if (!have) {
        static unsigned long long counter = 0;
        unsigned long long seed = (unsigned long long)time(NULL) ^ ((unsigned long long)clock() << 21) ^ (++counter << 40);
        for (i = 0; i < n; i++) {
            seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
            raw[i] = (unsigned char)((seed >> 33) & 0xFF);
        }
    }
    out = v_hash_hex(raw, n);
    return out;
}


