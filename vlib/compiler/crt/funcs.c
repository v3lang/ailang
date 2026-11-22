#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

typedef struct Value {
    long long tag;
    union { long long i; double f; void *p; } u;
} Value;

typedef struct Arr {
    long long len;
    long long cap;
    Value *data;
} Arr;

static long long g_argc;
static char **g_argv;
static const char *g_source_path;

static void v_die(const char *what) {
    fprintf(stderr, "vlang: %s\n", what);
    exit(2);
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

static Value v_float_tag(double x, long long tag) {
    Value v;
    v.tag = tag;
    v.u.f = x;
    return v;
}

static Value v_float(double x) {
    return v_float_tag(x, 19);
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

static char *v_strdup_len(const char *s, long long n) {
    char *p = (char *)malloc((size_t)n + 1);
    if (!p) v_die("out of memory");
    if (n) memcpy(p, s, (size_t)n);
    p[n] = 0;
    return p;
}

static char *v_strdup(const char *s) {
    return v_strdup_len(s, (long long)strlen(s));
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


static Value v_to_str(Value v) {
    if (v.tag == 1) return v;
    if (v.tag == 2) return v_str(v.u.i ? "true" : "false");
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
                char *n = (char *)malloc(strlen(out) + strlen(si) + 4);
                if (!n) v_die("out of memory");
                strcpy(n, out);
                if (i) strcat(n, ", ");
                strcat(n, si);
                strcat(n, "]");
                out = n;
            }
            return v_str(out);
        }
    }
    if (v.tag >= 100) return v_str("<struct>");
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

static Value v_add(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        Value sa = v_to_str(a), sb = v_to_str(b);
        const char *x = (const char *)sa.u.p, *y = (const char *)sb.u.p;
        char *p = (char *)malloc(strlen(x) + strlen(y) + 1);
        if (!p) v_die("out of memory");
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
    if (d == 0) v_die("division by zero");
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) / (double)d);
    return v_int(v_to_i(a) / d);
}

static Value v_mod(Value a, Value b) {
    long long d = v_to_i(b);
    if (d == 0) v_die("division by zero");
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

static Value v_lt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c < 0); }
static Value v_le(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c <= 0); }
static Value v_gt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c > 0); }
static Value v_ge(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c >= 0); }

static Value v_inc(Value a, long long d) {
    Value r = v_add(a, v_int(d));
    r.tag = a.tag;
    return r;
}

static Value v_arr_new(void) {
    Arr *a = (Arr *)malloc(sizeof(Arr));
    if (!a) v_die("out of memory");
    a->len = 0;
    a->cap = 0;
    a->data = NULL;
    return v_obj(3, a);
}

static Value v_arr_pushv(Value arr, Value item) {
    Arr *a;
    if (arr.tag != 3 || !arr.u.p) v_die("push on non-array");
    a = (Arr *)arr.u.p;
    if (a->len == a->cap) {
        long long nc = a->cap ? a->cap * 2 : 8;
        Value *nd = (Value *)realloc(a->data, (size_t)nc * sizeof(Value));
        if (!nd) v_die("out of memory");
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

static Value v_index(Value base, Value idx) {
    long long i = v_to_i(idx);
    if (base.tag == 1) {
        const char *s = (const char *)base.u.p;
        long long n = (long long)strlen(s);
        if (i < 0 || i >= n) v_die("array index out of bounds");
        return v_str(v_strdup_len(s + i, 1));
    }
    if (base.tag == 3 && base.u.p) {
        Arr *a = (Arr *)base.u.p;
        if (i < 0 || i >= a->len) v_die("array index out of bounds");
        return a->data[i];
    }
    v_die("index on non-array");
    return v_int(0);
}

static Value v_set_index(Value base, Value idx, Value item) {
    long long i = v_to_i(idx);
    if (base.tag != 3 || !base.u.p) v_die("index on non-array");
    Arr *a = (Arr *)base.u.p;
    if (i < 0 || i >= a->len) v_die("array index out of bounds");
    a->data[i] = item;
    return item;
}

static Value v_len(Value v) {
    if (v.tag == 1) return v_int((long long)strlen((const char *)v.u.p));
    if (v.tag == 3 && v.u.p) return v_int(((Arr *)v.u.p)->len);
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
        free(s);
    } else if (v.tag == 3 && v.u.p) {
        Arr *a = (Arr *)v.u.p;
        fputc('[', f);
        for (long long i = 0; i < a->len; i++) {
            if (i) fputs(", ", f);
            v_print_value(a->data[i], f);
        }
        fputc(']', f);
    } else if (v.tag >= 100) {
        fputs("<struct>", f);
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
    char *p = (char *)malloc(2);
    if (!p) v_die("out of memory");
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
    buf = (char *)malloc((size_t)n + 1);
    if (!buf) { fclose(f); v_die("out of memory"); }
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
