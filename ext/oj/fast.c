// Copyright (c) 2012 Peter Ohler. All rights reserved.
// Licensed under the MIT License. See LICENSE file in the project root for
// license details.

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if !IS_WINDOWS
#include <sys/stat.h>
#endif

#include "dump.h"
#include "encode.h"
#include "mem.h"
#include "oj.h"

// maximum to allocate on the stack, arbitrary limit
#define SMALL_JSON 65536
#define MAX_STACK 100
// #define BATCH_SIZE	(4096 / sizeof(struct _leaf) - 1)
#define BATCH_SIZE 100

// Support for compaction
#ifdef HAVE_RB_GC_MARK_MOVABLE
#define mark rb_gc_mark_movable
#else
#define mark rb_gc_mark
#endif

typedef struct _batch {
    struct _batch *next;
    int            next_avail;
    struct _leaf   leaves[BATCH_SIZE];
} *Batch;

typedef struct _doc {
    Leaf          data;
    Leaf         *where;                  // points to current location
    Leaf          where_path[MAX_STACK];  // points to head of path
    char         *json;
    unsigned long size;  // number of leaves/branches in the doc
    VALUE         self;
    Batch         batches;
    struct _batch batch0;
} *Doc;

typedef struct _parseInfo {
    char  *str;  // buffer being read from
    char  *s;    // current position in buffer
    char  *end;  // end of buffer
    Doc    doc;
    void  *stack_min;
    size_t str_len;
} *ParseInfo;

#ifndef NOINLINE
#if defined(__GNUC__) || defined(__clang__)
#define NOINLINE(x) __attribute__((__noinline__)) x
#elif defined(_MSC_VER)
#define NOINLINE(x) __declspec(noinline) x
#else
#define NOINLINE(x) x
#endif
#endif

static void leaf_init(Leaf leaf, int type);
NOINLINE(static Leaf leaf_new(Doc doc, int type));
static void  leaf_append_element(Leaf parent, Leaf element);
static VALUE leaf_value(Doc doc, Leaf leaf);
static void  leaf_fixnum_value(Leaf leaf);
static void  leaf_float_value(Leaf leaf);
static VALUE leaf_array_value(Doc doc, Leaf leaf);
static VALUE leaf_hash_value(Doc doc, Leaf leaf);

static Leaf  read_next(ParseInfo pi);
static Leaf  read_obj(ParseInfo pi);
static Leaf  read_array(ParseInfo pi);
static Leaf  read_str(ParseInfo pi);
static Leaf  read_num(ParseInfo pi);
static Leaf  read_true(ParseInfo pi);
static Leaf  read_false(ParseInfo pi);
static Leaf  read_nil(ParseInfo pi);
static void  next_non_white(ParseInfo pi);
static char *read_quoted_value(ParseInfo pi);
static void  skip_comment(ParseInfo pi);
NORETURN(NOINLINE(static void fast_raise_error(ParseInfo pi, const char *msg, int line)));

#define fast_error(pi, msg) fast_raise_error((pi), (msg), __LINE__)

static VALUE protect_open_proc(VALUE x);
static VALUE parse_json(VALUE clas, char *json, size_t len, bool given);
static void  each_leaf(Doc doc, VALUE self, Leaf *stack, size_t depth);
static int   move_step(Doc doc, const char *path, const char *end, int loc);
static Leaf  get_doc_leaf(Doc doc, const char *path, size_t plen);
static Leaf  get_leaf(Leaf *stack, Leaf *lp, const char *path, const char *end);
static void  each_value(Doc doc, Leaf leaf, VALUE self);

VALUE oj_doc_class = Qundef;

inline static void next_non_white(ParseInfo pi) {
    for (; 1; pi->s++) {
        switch (*pi->s) {
        case ' ':
        case '\t':
        case '\f':
        case '\n':
        case '\r': break;
        case '/':
            skip_comment(pi);
            // A comment that is not terminated by a newline ends on the null
            // terminator. Stop here so the loop does not step past it.
            if ('\0' == *pi->s) {
                return;
            }
            break;
        default: return;
        }
    }
}

inline static bool is_value_end(char c) {
    switch (c) {
    case '\0':
    case ' ':
    case '\t':
    case '\f':
    case '\n':
    case '\r':
    case '/':
    case ',':
    case ']':
    case '}': return true;
    default: return false;
    }
}

inline static char *ulong_fill(char *s, size_t num) {
    char  buf[32];
    char *b = buf + sizeof(buf) - 1;

    *b-- = '\0';
    b    = oj_longlong_to_string((long long)num, false, b);
    if ('\0' == *b) {
        b--;
        *b = '0';
    }
    for (; '\0' != *b; b++, s++) {
        *s = *b;
    }
    return s;
}

inline static void leaf_init(Leaf leaf, int type) {
    leaf->next        = 0;
    leaf->rtype       = type;
    leaf->parent_type = T_NONE;
    switch (type) {
    case T_ARRAY:
    case T_HASH:
        leaf->elements   = 0;
        leaf->value_type = COL_VAL;
        break;
    case T_NIL:
        leaf->value      = Qnil;
        leaf->value_type = RUBY_VAL;
        break;
    case T_TRUE:
        leaf->value      = Qtrue;
        leaf->value_type = RUBY_VAL;
        break;
    case T_FALSE:
        leaf->value      = Qfalse;
        leaf->value_type = RUBY_VAL;
        break;
    case T_FIXNUM:
    case T_FLOAT:
    case T_STRING:
    default: leaf->value_type = STR_VAL; break;
    }
}

static void fast_raise_error(ParseInfo pi, const char *msg, int line) {
    _oj_raise_error(msg, pi->str, pi->s, __FILE__, line);
}

static Leaf leaf_new(Doc doc, int type) {
    Leaf leaf;

    if (0 == doc->batches || BATCH_SIZE == doc->batches->next_avail) {
        Batch b = OJ_R_ALLOC(struct _batch);

        // Initializes all leaves with a NO_VAL value_type
        memset(b, 0, sizeof(struct _batch));
        b->next       = doc->batches;
        doc->batches  = b;
        b->next_avail = 0;
    }
    leaf = &doc->batches->leaves[doc->batches->next_avail];
    doc->batches->next_avail++;
    leaf_init(leaf, type);

    return leaf;
}

inline static void leaf_append_element(Leaf parent, Leaf element) {
    if (0 == parent->elements) {
        parent->elements = element;
        element->next    = element;
    } else {
        element->next          = parent->elements->next;
        parent->elements->next = element;
        parent->elements       = element;
    }
}

static VALUE leaf_value(Doc doc, Leaf leaf) {
    if (RUBY_VAL != leaf->value_type) {
        switch (leaf->rtype) {
        case T_NIL: leaf->value = Qnil; break;
        case T_TRUE: leaf->value = Qtrue; break;
        case T_FALSE: leaf->value = Qfalse; break;
        case T_FIXNUM: leaf_fixnum_value(leaf); break;
        case T_FLOAT: leaf_float_value(leaf); break;
        case T_STRING:
            leaf->value      = rb_utf8_str_new(leaf->str, (long)leaf->str_len);
            leaf->value_type = RUBY_VAL;
            break;
        case T_ARRAY: return leaf_array_value(doc, leaf); break;
        case T_HASH: return leaf_hash_value(doc, leaf); break;
        default: rb_raise(rb_const_get_at(Oj, rb_intern("Error")), "Unexpected type %02x.", leaf->rtype); break;
        }
    }
    return leaf->value;
}

inline static Doc self_doc(VALUE self) {
    Doc doc = DATA_PTR(self);

    if (0 == doc) {
        rb_raise(rb_eIOError, "Document already closed or not open.");
    }
    return doc;
}

static void skip_comment(ParseInfo pi) {
    pi->s++;  // skip first /
    if ('*' == *pi->s) {
        pi->s++;
        for (; '\0' != *pi->s; pi->s++) {
            if ('*' == *pi->s && '/' == *(pi->s + 1)) {
                pi->s++;
                return;
            }
        }
        // The loop only ends on the null terminator so the comment was never
        // closed.
        fast_error(pi, "comment not terminated");
    } else if ('/' == *pi->s) {
        for (; 1; pi->s++) {
            switch (*pi->s) {
            case '\n':
            case '\r':
            case '\f':
            case '\0': return;
            default: break;
            }
        }
    } else {
        fast_error(pi, "invalid comment");
    }
}

#ifdef RUBINIUS_RUBY
#define NUM_MAX 0x07FFFFFF
#else
#define NUM_MAX (FIXNUM_MAX >> 8)
#endif

static void validate_integer_size(size_t limit, char *head, char *tail) {
    size_t total       = (size_t)(tail - head);
    bool   has_sign    = (head[0] == '-' || head[0] == '+');
    size_t digit_count = total - (has_sign ? 1 : 0);

    if (digit_count > limit) {
        rb_raise(oj_parse_error_class,
                 "integer exceeds :max_integer_digits (%lu > %lu)",
                 (unsigned long)digit_count,
                 (unsigned long)limit);
    }
}

static void leaf_fixnum_value(Leaf leaf) {
    char   *s   = leaf->str;
    int64_t n   = 0;
    int     neg = 0;
    int     big = 0;

    if ('-' == *s) {
        s++;
        neg = 1;
    } else if ('+' == *s) {
        s++;
    }
    for (; '0' <= *s && *s <= '9'; s++) {
        if (big) {
            // n is not used for a big number, the rest of the digits would
            // only overflow it.
            continue;
        }
        n = n * 10 + (*s - '0');
        if (NUM_MAX <= n) {
            big = 1;
        }
    }
    if (big) {
        size_t limit = oj_default_options.max_integer_digits;
        char   c     = *s;

        if (0 < limit) {
            validate_integer_size(limit, leaf->str, s);
        }

        *s          = '\0';
        leaf->value = rb_cstr_to_inum(leaf->str, 10, 0);
        *s          = c;
    } else {
        if (neg) {
            n = -n;
        }
        leaf->value = rb_ll2inum(n);
    }
    leaf->value_type = RUBY_VAL;
}

static void leaf_float_value(Leaf leaf) {
    leaf->value      = rb_float_new(rb_cstr_to_dbl(leaf->str, 1));
    leaf->value_type = RUBY_VAL;
}

static VALUE leaf_array_value(Doc doc, Leaf leaf) {
    volatile VALUE a = rb_ary_new();

    if (0 != leaf->elements) {
        Leaf first = leaf->elements->next;
        Leaf e     = first;

        do {
            rb_ary_push(a, leaf_value(doc, e));
            e = e->next;
        } while (e != first);
    }
    return a;
}

static VALUE leaf_hash_value(Doc doc, Leaf leaf) {
    volatile VALUE h = rb_hash_new();

    if (0 != leaf->elements) {
        Leaf           first = leaf->elements->next;
        Leaf           e     = first;
        volatile VALUE key;

        do {
            key = rb_utf8_str_new(e->key, (long)e->key_len);
            rb_hash_aset(h, key, leaf_value(doc, e));
            e = e->next;
        } while (e != first);
    }
    return h;
}

static Leaf read_next(ParseInfo pi) {
    Leaf leaf = 0;

    if ((void *)&leaf < pi->stack_min) {
        rb_raise(rb_eSysStackError, "JSON is too deeply nested");
    }
    next_non_white(pi);  // skip white space
    switch (*pi->s) {
    case '{': leaf = read_obj(pi); break;
    case '[': leaf = read_array(pi); break;
    case '"': leaf = read_str(pi); break;
    case '+':
    case '-':
    case '0':
    case '1':
    case '2':
    case '3':
    case '4':
    case '5':
    case '6':
    case '7':
    case '8':
    case '9': leaf = read_num(pi); break;
    case 't': leaf = read_true(pi); break;
    case 'f': leaf = read_false(pi); break;
    case 'n': leaf = read_nil(pi); break;
    case '\0':
    default: break;  // returns 0
    }
    pi->doc->size++;

    return leaf;
}

static Leaf read_obj(ParseInfo pi) {
    Leaf        h = leaf_new(pi->doc, T_HASH);
    char       *end;
    const char *key  = 0;
    size_t      klen = 0;
    Leaf        val  = 0;

    pi->s++;
    next_non_white(pi);
    if ('}' == *pi->s) {
        pi->s++;
        return h;
    }
    while (1) {
        next_non_white(pi);
        key  = 0;
        klen = 0;
        val  = 0;
        if ('"' != *pi->s || 0 == (key = read_quoted_value(pi))) {
            fast_error(pi, "unexpected character");
        }
        klen = pi->str_len;
        next_non_white(pi);
        if (':' == *pi->s) {
            pi->s++;
        } else {
            fast_error(pi, "invalid format, expected :");
        }
        if (0 == (val = read_next(pi))) {
            // printf("*** '%s'\n", pi->s);
            fast_error(pi, "unexpected character");
        }
        end              = pi->s;
        val->key         = key;
        val->key_len     = klen;
        val->parent_type = T_HASH;
        leaf_append_element(h, val);
        next_non_white(pi);
        if ('}' == *pi->s) {
            pi->s++;
            *end = '\0';
            break;
        } else if (',' == *pi->s) {
            pi->s++;
        } else {
            // printf("*** '%s'\n", pi->s);
            fast_error(pi, "invalid format, expected , or } while in an object");
        }
        *end = '\0';
    }
    return h;
}

static Leaf read_array(ParseInfo pi) {
    Leaf  a = leaf_new(pi->doc, T_ARRAY);
    Leaf  e;
    char *end;
    int   cnt = 0;

    pi->s++;
    next_non_white(pi);
    if (']' == *pi->s) {
        pi->s++;
        return a;
    }
    while (1) {
        next_non_white(pi);
        if (0 == (e = read_next(pi))) {
            fast_error(pi, "unexpected character");
        }
        cnt++;
        e->index       = cnt;
        e->parent_type = T_ARRAY;
        leaf_append_element(a, e);
        end = pi->s;
        next_non_white(pi);
        if (',' == *pi->s) {
            pi->s++;
        } else if (']' == *pi->s) {
            pi->s++;
            *end = '\0';
            break;
        } else {
            fast_error(pi, "invalid format, expected , or ] while in an array");
        }
        *end = '\0';
    }
    return a;
}

static Leaf read_str(ParseInfo pi) {
    Leaf leaf = leaf_new(pi->doc, T_STRING);

    leaf->str     = read_quoted_value(pi);
    leaf->str_len = pi->str_len;

    return leaf;
}

static Leaf read_num(ParseInfo pi) {
    char *start = pi->s;
    int   type  = T_FIXNUM;
    Leaf  leaf;
    bool  has_digit = false;
    bool  has_exp   = true;

    // read_next() sends a leading '+' here as well, and Oj.load() takes one.
    if ('-' == *pi->s || '+' == *pi->s) {
        pi->s++;
    }
    // digits
    for (; '0' <= *pi->s && *pi->s <= '9'; pi->s++) {
        has_digit = true;
    }
    if ('.' == *pi->s) {
        type = T_FLOAT;
        pi->s++;
        for (; '0' <= *pi->s && *pi->s <= '9'; pi->s++) {
            has_digit = true;
        }
    }
    if ('e' == *pi->s || 'E' == *pi->s) {
        // An exponent makes it a float whether or not a '.' was seen. Without
        // this leaf_fixnum_value() stops reading at the 'e' and the exponent is
        // dropped.
        type    = T_FLOAT;
        has_exp = false;
        pi->s++;
        if ('-' == *pi->s || '+' == *pi->s) {
            pi->s++;
        }
        for (; '0' <= *pi->s && *pi->s <= '9'; pi->s++) {
            has_exp = true;
        }
    }
    if (!has_digit || !has_exp || !is_value_end(*pi->s)) {
        fast_error(pi, "invalid number");
    }
    leaf      = leaf_new(pi->doc, type);
    leaf->str = start;

    return leaf;
}

static Leaf read_true(ParseInfo pi) {
    Leaf leaf = leaf_new(pi->doc, T_TRUE);

    pi->s++;
    if ('r' != *pi->s || 'u' != *(pi->s + 1) || 'e' != *(pi->s + 2)) {
        fast_error(pi, "invalid format, expected 'true'");
    }
    pi->s += 3;

    return leaf;
}

static Leaf read_false(ParseInfo pi) {
    Leaf leaf = leaf_new(pi->doc, T_FALSE);

    pi->s++;
    if ('a' != *pi->s || 'l' != *(pi->s + 1) || 's' != *(pi->s + 2) || 'e' != *(pi->s + 3)) {
        fast_error(pi, "invalid format, expected 'false'");
    }
    pi->s += 4;

    return leaf;
}

static Leaf read_nil(ParseInfo pi) {
    Leaf leaf = leaf_new(pi->doc, T_NIL);

    pi->s++;
    if ('u' != *pi->s || 'l' != *(pi->s + 1) || 'l' != *(pi->s + 2)) {
        fast_error(pi, "invalid format, expected 'nil'");
    }
    pi->s += 3;

    return leaf;
}

static uint32_t read_4hex(ParseInfo pi, const char *h) {
    uint32_t b = 0;
    int      i;

    for (i = 0; i < 4; i++, h++) {
        b = b << 4;
        if ('0' <= *h && *h <= '9') {
            b += *h - '0';
        } else if ('A' <= *h && *h <= 'F') {
            b += *h - 'A' + 10;
        } else if ('a' <= *h && *h <= 'f') {
            b += *h - 'a' + 10;
        } else {
            fast_error(pi, "invalid hex character");
        }
    }
    return b;
}

static char *unicode_to_chars(ParseInfo pi, char *t, uint32_t code) {
    if (0x0000007F >= code) {
        *t++ = (char)code;
    } else if (0x000007FF >= code) {
        *t++ = 0xC0 | (code >> 6);
        *t++ = 0x80 | (0x3F & code);
    } else if (0x0000FFFF >= code) {
        *t++ = 0xE0 | (code >> 12);
        *t++ = 0x80 | ((code >> 6) & 0x3F);
        *t++ = 0x80 | (0x3F & code);
    } else if (0x001FFFFF >= code) {
        *t++ = 0xF0 | (code >> 18);
        *t++ = 0x80 | ((code >> 12) & 0x3F);
        *t++ = 0x80 | ((code >> 6) & 0x3F);
        *t++ = 0x80 | (0x3F & code);
    } else if (0x03FFFFFF >= code) {
        *t++ = 0xF8 | (code >> 24);
        *t++ = 0x80 | ((code >> 18) & 0x3F);
        *t++ = 0x80 | ((code >> 12) & 0x3F);
        *t++ = 0x80 | ((code >> 6) & 0x3F);
        *t++ = 0x80 | (0x3F & code);
    } else if (0x7FFFFFFF >= code) {
        *t++ = 0xFC | (code >> 30);
        *t++ = 0x80 | ((code >> 24) & 0x3F);
        *t++ = 0x80 | ((code >> 18) & 0x3F);
        *t++ = 0x80 | ((code >> 12) & 0x3F);
        *t++ = 0x80 | ((code >> 6) & 0x3F);
        *t++ = 0x80 | (0x3F & code);
    } else {
        fast_error(pi, "invalid Unicode character");
    }
    return t;
}

// Assume the value starts immediately and goes until the quote character is
// reached again. Do not read the character after the terminating quote.
static char *read_quoted_value(ParseInfo pi) {
    char *value = 0;
    char *h     = pi->s;  // head
    char *t     = h;      // tail

    h++;  // skip quote character
    t++;
    value = h;
    for (; '"' != *h; h++, t++) {
        if ('\0' == *h) {
            pi->s = h;
            if (h < pi->end) {
                fast_error(pi, "NULL byte in string");
            }
            fast_error(pi, "quoted string not terminated");
        } else if ('\\' == *h) {
            h++;
            switch (*h) {
            case 'n': *t = '\n'; break;
            case 'r': *t = '\r'; break;
            case 't': *t = '\t'; break;
            case 'f': *t = '\f'; break;
            case 'b': *t = '\b'; break;
            case '"': *t = '"'; break;
            case '/': *t = '/'; break;
            case '\\': *t = '\\'; break;
            case 'u': {
                uint32_t code;

                h++;
                code = read_4hex(pi, h);
                h += 3;
                if (0x0000D800 <= code && code <= 0x0000DBFF) {
                    uint32_t c1 = (code - 0x0000D800) & 0x000003FF;
                    uint32_t c2;

                    h++;
                    if ('\\' != *h || 'u' != *(h + 1)) {
                        pi->s = h;
                        fast_error(pi, "invalid escaped character");
                    }
                    h += 2;
                    c2 = read_4hex(pi, h);
                    h += 3;
                    if (c2 < 0x0000DC00 || 0x0000DFFF < c2) {
                        pi->s = h - 5;
                        fast_error(pi, "invalid escaped character");
                    }
                    c2   = (c2 - 0x0000DC00) & 0x000003FF;
                    code = ((c1 << 10) | c2) + 0x00010000;
                } else if (0x0000DC00 <= code && code <= 0x0000DFFF) {
                    pi->s = h;
                    fast_error(pi, "invalid escaped character");
                }
                t = unicode_to_chars(pi, t, code);
                t--;
                break;
            }
            default:
                pi->s = h;
                fast_error(pi, "invalid escaped character");
                break;
            }
        } else if (t != h) {
            *t = *h;
        }
    }
    pi->str_len = (size_t)(t - value);
    *t          = '\0';  // terminate value
    pi->s       = h + 1;

    return value;
}

// doc support functions
inline static void doc_init(Doc doc) {
    memset(doc, 0, sizeof(struct _doc));
    doc->where   = doc->where_path;
    doc->self    = Qundef;
    doc->batches = &doc->batch0;
}

static void doc_free(Doc doc) {
    if (0 != doc) {
        Batch b;

        while (0 != (b = doc->batches)) {
            doc->batches = doc->batches->next;
            if (&doc->batch0 != b) {
                OJ_R_FREE(b);
            }
        }
        OJ_R_FREE(doc->json);
        OJ_R_FREE(doc);
    }
}

static VALUE protect_open_proc(VALUE x) {
    ParseInfo pi = (ParseInfo)x;
    char     *end;

    pi->doc->data = read_next(pi);  // parse
    end           = pi->s;
    next_non_white(pi);
    while (pi->s < pi->end && '\0' == *pi->s) {
        pi->s++;
    }
    if (pi->s < pi->end) {
        if (NULL == pi->doc->data) {
            fast_error(pi, "unexpected character");
        } else {
            fast_error(pi, "unexpected characters after the JSON document");
        }
    }
    // read_obj() and read_array() terminate each value where it ends. The top
    // level value has no closing delimiter to do that on, so a number leaf runs
    // to the end of the document unless it is terminated here.
    *end            = '\0';
    *pi->doc->where = pi->doc->data;
    pi->doc->where  = pi->doc->where_path;
    if (rb_block_given_p()) {
        return rb_yield(pi->doc->self);  // caller processing
    }
    return Qnil;
}

static void free_doc_cb(void *x) {
    Doc doc = (Doc)x;

    if (0 != doc) {
        doc_free(doc);
    }
}

static void mark_leaf(Leaf leaf) {
    if (NULL != leaf) {
        switch (leaf->value_type) {
        case COL_VAL:
            if (NULL != leaf->elements) {
                Leaf first = leaf->elements->next;
                Leaf e     = first;

                do {
                    mark_leaf(e);
                    e = e->next;
                } while (e != first);
            }
            break;
        case RUBY_VAL: mark(leaf->value); break;

        default: break;
        }
    }
}

static void mark_doc(void *ptr) {
    if (NULL != ptr) {
        Doc doc = (Doc)ptr;

        mark(doc->self);
        mark_leaf(doc->data);
    }
}
#ifdef HAVE_RB_GC_MARK_MOVABLE
static void compact_leaf(Leaf leaf) {
    if (NULL != leaf) {
        switch (leaf->value_type) {
        case COL_VAL:
            if (NULL != leaf->elements) {
                Leaf first = leaf->elements->next;
                Leaf e     = first;

                do {
                    compact_leaf(e);
                    e = e->next;
                } while (e != first);
            }
            break;
        case RUBY_VAL: leaf->value = rb_gc_location(leaf->value); break;

        default: break;
        }
    }
}

static void compact_doc(void *ptr) {
    Doc doc = (Doc)ptr;

    if (doc) {
        doc->self = rb_gc_location(doc->self);
        compact_leaf(doc->data);
    }
}
#endif

static const rb_data_type_t oj_doc_type = {
    "Oj/doc",
    {
        mark_doc,
        free_doc_cb,
        NULL,
#ifdef HAVE_RB_GC_MARK_MOVABLE
        compact_doc,
#endif
    },
    0,
    0,
};

// The GC marks a doc on the stack of whichever Thread or Fiber is running at
// the time and not on the stack the doc was parsed on. The stack a parse may
// use is therefore a part of the smallest of those stacks, the machine stack
// of a Fiber unless the sizes were changed, so that a doc that can be parsed
// can also be marked. It is set in oj_init_doc().
static size_t parse_stack_limit = 0;

static size_t smallest_stack_size(void) {
    // the Ruby default for a Fiber, 256K or 512K
    size_t size   = 64 * 1024 * sizeof(VALUE);
    VALUE  params = Qnil;

    if (rb_const_defined_at(rb_cObject, rb_intern("RubyVM"))) {
        VALUE vm = rb_const_get_at(rb_cObject, rb_intern("RubyVM"));

        if (T_CLASS == rb_type(vm) && rb_const_defined_at(vm, rb_intern("DEFAULT_PARAMS"))) {
            params = rb_const_get_at(vm, rb_intern("DEFAULT_PARAMS"));
        }
    }
    if (T_HASH == rb_type(params)) {
        VALUE fiber  = rb_hash_aref(params, ID2SYM(rb_intern("fiber_machine_stack_size")));
        VALUE thread = rb_hash_aref(params, ID2SYM(rb_intern("thread_machine_stack_size")));

        if (FIXNUM_P(fiber) && 0 < FIX2LONG(fiber)) {
            size = (size_t)FIX2LONG(fiber);
        }
        if (FIXNUM_P(thread) && 0 < FIX2LONG(thread) && (size_t)FIX2LONG(thread) < size) {
            size = (size_t)FIX2LONG(thread);
        }
    }
    return size;
}

static VALUE parse_json(VALUE clas, char *json, size_t len, bool given) {
    struct _parseInfo pi;
    volatile VALUE    result = Qnil;
    Doc               doc;
    int               ex = 0;
    volatile VALUE    self;

    doc = OJ_R_ALLOC_N(struct _doc, 1);

    // skip UTF-8 BOM if present
    if (3 <= len && 0xEF == (uint8_t)*json && 0xBB == (uint8_t)json[1] && 0xBF == (uint8_t)json[2]) {
        pi.str = json + 3;
    } else {
        pi.str = json;
    }
    pi.s       = pi.str;
    pi.end     = json + len;
    pi.str_len = 0;
    doc_init(doc);
    pi.doc = doc;
    // the stack grows down, let no more than parse_stack_limit of it be used
    pi.stack_min = (void *)((char *)&pi - parse_stack_limit);

    doc->json = json;
    self      = TypedData_Wrap_Struct(clas, &oj_doc_type, doc);
    doc->self = self;
    result    = rb_protect(protect_open_proc, (VALUE)&pi, &ex);
    if (given || 0 != ex) {
        // The doc is detached from its wrapper so the GC will not free it.
        // doc_free() releases both the doc and its json buffer (doc->json), so
        // the caller must not free json separately.
        if (NULL != DATA_PTR(self)) {
            DATA_PTR(self) = NULL;
            doc_free(doc);
        }
    } else {
        result = doc->self;
    }
    if (0 != ex) {
        rb_jump_tag(ex);
    }
    return result;
}

static Leaf get_doc_leaf(Doc doc, const char *path, size_t plen) {
    Leaf leaf = *doc->where;

    if (0 != doc->data && 0 != path) {
        const char *end = path + plen;
        Leaf        stack[MAX_STACK];
        Leaf       *lp;

        if (path < end && '/' == *path) {
            path++;
            *stack = doc->data;
            lp     = stack;
        } else if (doc->where == doc->where_path) {
            *stack = doc->data;
            lp     = stack;
        } else {
            size_t cnt = doc->where - doc->where_path;

            if (MAX_STACK <= cnt) {
                rb_raise(rb_const_get_at(Oj, rb_intern("DepthError")), "Path too deep. Limit is %d levels.", MAX_STACK);
            }
            memcpy(stack, doc->where_path, sizeof(Leaf) * (cnt + 1));
            lp = stack + cnt;
        }
        return get_leaf(stack, lp, path, end);
    }
    return leaf;
}

static const char *next_slash(const char *s, const char *end) {
    for (; s < end; s++) {
        if ('\\' == *s) {
            s++;
            if (s >= end) {
                break;
            }
        } else if ('/' == *s) {
            return s;
        }
    }
    return NULL;
}

static bool key_match(const char *pat, size_t plen, const char *key, size_t klen) {
    const char *pend = pat + plen;
    const char *kend = key + klen;

    for (; pat < pend; pat++, key++) {
        if ('\\' == *pat && pat + 1 < pend) {
            pat++;
        }
        if (key >= kend || *pat != *key) {
            return false;
        }
    }
    return key == kend;
}

// Reads the array index at the start of a path. An index that does not fit in
// a size_t is read as SIZE_MAX, which is past the end of any array.
static const char *read_index(const char *path, const char *end, size_t *index) {
    size_t i = 0;

    for (; path < end && '0' <= *path && *path <= '9'; path++) {
        size_t d = (size_t)(*path - '0');

        if ((SIZE_MAX - d) / 10 < i) {
            i = SIZE_MAX;
        } else {
            i = i * 10 + d;
        }
    }
    *index = i;

    return path;
}

static Leaf get_leaf(Leaf *stack, Leaf *lp, const char *path, const char *end) {
    Leaf leaf = *lp;

    if (MAX_STACK <= (lp + 1) - stack) {
        rb_raise(rb_const_get_at(Oj, rb_intern("DepthError")), "Path too deep. Limit is %d levels.", MAX_STACK);
    }
    if (path < end) {
        if (path + 1 < end && '.' == *path && '.' == *(path + 1)) {
            path += 2;
            if (path < end && '/' == *path) {
                path++;
            }
            if (stack < lp) {
                leaf = get_leaf(stack, lp - 1, path, end);
            } else {
                return 0;
            }
        } else if (NULL == leaf->elements) {
            leaf = NULL;
        } else if (STR_VAL == leaf->value_type || RUBY_VAL == leaf->value_type) {
            // We are trying to get a children of a leaf, which
            // doesn't exist.
            leaf = NULL;
        } else if (COL_VAL == leaf->value_type) {
            Leaf first = leaf->elements->next;
            Leaf e     = first;
            int  type  = leaf->rtype;

            leaf = NULL;
            if (T_ARRAY == type) {
                size_t cnt;

                path = read_index(path, end, &cnt);
                if (path < end && '/' == *path) {
                    path++;
                }
                do {
                    if (1 >= cnt) {
                        lp++;
                        *lp  = e;
                        leaf = get_leaf(stack, lp, path, end);
                        break;
                    }
                    cnt--;
                    e = e->next;
                } while (e != first);
            } else if (T_HASH == type) {
                const char *key   = path;
                const char *slash = next_slash(path, end);
                size_t      klen;

                leaf = NULL;
                if (0 == slash) {
                    klen = (size_t)(end - key);
                    path = end;
                } else {
                    klen = (size_t)(slash - key);
                    path = slash + 1;
                }
                do {
                    if (key_match(key, klen, e->key, e->key_len)) {
                        lp++;
                        *lp  = e;
                        leaf = get_leaf(stack, lp, path, end);
                        break;
                    }
                    e = e->next;
                } while (e != first);
            }
        }
    }
    return leaf;
}

static void each_leaf(Doc doc, VALUE self, Leaf *stack, size_t depth) {
    Leaf leaf = stack[depth];

    if (COL_VAL == leaf->value_type) {
        if (0 != leaf->elements) {
            Leaf first = leaf->elements->next;
            Leaf e     = first;

            if (MAX_STACK <= depth + 1) {
                rb_raise(rb_const_get_at(Oj, rb_intern("DepthError")), "Path too deep. Limit is %d levels.", MAX_STACK);
            }
            do {
                stack[depth + 1]           = e;
                doc->where_path[depth + 1] = e;
                each_leaf(doc, self, stack, depth + 1);
                e = e->next;
            } while (e != first);
        }
    } else {
        Leaf *where = doc->where_path + depth;

        doc->where = where;
        rb_yield(self);
        if (NULL == DATA_PTR(self)) {
            rb_raise(rb_eIOError, "Document closed.");
        }
        // The block can move the doc, so the walk keeps its own path to put
        // back.
        if (doc->where != where || *where != leaf) {
            memcpy(doc->where_path, stack, sizeof(Leaf) * (depth + 1));
        }
    }
}

static int move_step(Doc doc, const char *path, const char *end, int loc) {
    if (MAX_STACK <= (doc->where + 1) - doc->where_path) {
        rb_raise(rb_const_get_at(Oj, rb_intern("DepthError")), "Path too deep. Limit is %d levels.", MAX_STACK);
    }
    if (path >= end) {
        loc = 0;
    } else {
        Leaf leaf;

        // A document with no root (empty or comment only JSON) has no leaf to
        // step from so the path can not be located.
        if (0 == doc->where || 0 == (leaf = *doc->where)) {
            return loc;
        }
        if (path + 1 < end && '.' == *path && '.' == *(path + 1)) {
            Leaf init = *doc->where;

            path += 2;
            if (doc->where == doc->where_path) {
                return loc;
            }
            if (path < end && '/' == *path) {
                path++;
            }
            *doc->where = 0;
            doc->where--;
            loc = move_step(doc, path, end, loc + 1);
            if (0 != loc) {
                doc->where++;
                *doc->where = init;
            }
        } else if (COL_VAL == leaf->value_type && 0 != leaf->elements) {
            Leaf first = leaf->elements->next;
            Leaf e     = first;

            if (T_ARRAY == leaf->rtype) {
                size_t cnt;

                path = read_index(path, end, &cnt);
                if (path < end && '/' == *path) {
                    path++;
                } else if (path < end) {
                    return loc;
                }
                do {
                    if (1 >= cnt) {
                        doc->where++;
                        *doc->where = e;
                        loc         = move_step(doc, path, end, loc + 1);
                        if (0 != loc) {
                            *doc->where = 0;
                            doc->where--;
                        }
                        break;
                    }
                    cnt--;
                    e = e->next;
                } while (e != first);
            } else if (T_HASH == leaf->rtype) {
                const char *key   = path;
                const char *slash = next_slash(path, end);
                size_t      klen;

                if (0 == slash) {
                    klen = (size_t)(end - key);
                    path = end;
                } else {
                    klen = (size_t)(slash - key);
                    path = slash + 1;
                }
                do {
                    if (key_match(key, klen, e->key, e->key_len)) {
                        doc->where++;
                        *doc->where = e;
                        loc         = move_step(doc, path, end, loc + 1);
                        if (0 != loc) {
                            *doc->where = 0;
                            doc->where--;
                        }
                        break;
                    }
                    e = e->next;
                } while (e != first);
            }
        }
    }
    return loc;
}

static void each_value(Doc doc, Leaf leaf, VALUE self) {
    if (COL_VAL == leaf->value_type) {
        if (0 != leaf->elements) {
            Leaf first = leaf->elements->next;
            Leaf e     = first;

            do {
                each_value(doc, e, self);
                e = e->next;
            } while (e != first);
        }
    } else {
        rb_yield(leaf_value(doc, leaf));
        if (NULL == DATA_PTR(self)) {
            rb_raise(rb_eIOError, "Document closed.");
        }
    }
}

// doc functions

/* @overload open(json) { |doc| ... } => Object
 *
 * Parses a JSON document String and then yields to the provided block if one
 * is given with an instance of the Oj::Doc as the single yield parameter. If
 * a block is not given then an Oj::Doc instance is returned and must be
 * closed with a call to the #close() method when no longer needed.
 *
 *   @param [String] json JSON document string
 * @yieldparam [Oj::Doc] doc parsed JSON document
 * @yieldreturn [Object] returns the result of the yield as the result of the
 * method call
 * @example
 *   Oj::Doc.open('[1,2,3]') { |doc| doc.size() }  #=> 4
 *   # or as an alternative
 *   doc = Oj::Doc.open('[1,2,3]')
 *   doc.size()  #=> 4
 *   doc.close()
 */
static VALUE doc_open(VALUE clas, VALUE str) {
    char          *json;
    size_t         len;
    volatile VALUE obj;
    int            given = rb_block_given_p();

    Check_Type(str, T_STRING);
    len  = RSTRING_LEN(str);
    json = OJ_R_ALLOC_N(char, len + 1);

    memcpy(json, RSTRING_PTR(str), len);
    json[len] = '\0';
    obj       = parse_json(clas, json, len, given);
    // json is owned by the doc and freed by doc_free(); do not free it here.
    return obj;
}

struct _fileRead {
    FILE       *f;
    char       *json;
    size_t      len;
    const char *path;
};

// Reads the file into a buffer. The file is closed by doc_file_close() even
// if this function raises so that no file descriptor is leaked.
static VALUE doc_file_body(VALUE x) {
    struct _fileRead *fr = (struct _fileRead *)x;

#if !IS_WINDOWS
    // Seeking to the end of a directory reports a different size on each file
    // system, so a directory is rejected before the size is read.
    struct stat info;

    if (0 != fstat(fileno(fr->f), &info)) {
        rb_raise(rb_eIOError, "Failed to stat %s. [%d:%s]", fr->path, errno, strerror(errno));
    }
    if (S_ISDIR(info.st_mode)) {
        rb_raise(rb_eIOError, "%s is a directory.", fr->path);
    }
#endif
    fseek(fr->f, 0, SEEK_END);
    fr->len = ftell(fr->f);
    if ((size_t)-1 == fr->len) {
        rb_raise(rb_const_get_at(Oj, rb_intern("LoadError")), "Failed to get the size of %s.", fr->path);
    }
    fr->json = OJ_R_ALLOC_N(char, fr->len + 1);

    fseek(fr->f, 0, SEEK_SET);
    if (fr->len != fread(fr->json, 1, fr->len, fr->f)) {
        OJ_R_FREE(fr->json);
        fr->json = NULL;
        rb_raise(rb_const_get_at(Oj, rb_intern("LoadError")),
                 "Failed to read %lu bytes from %s.",
                 (unsigned long)fr->len,
                 fr->path);
    }
    fr->json[fr->len] = '\0';

    return Qnil;
}

// Closes the file even if the read fails or the allocation raises so that no
// file descriptor is leaked.
static VALUE doc_file_close(VALUE x) {
    struct _fileRead *fr = (struct _fileRead *)x;

    if (NULL != fr->f) {
        fclose(fr->f);
        fr->f = NULL;
    }

    return Qnil;
}

/* @overload open_file(filename) { |doc| ... } => Object
 *
 * Parses a JSON document from a file and then yields to the provided block if
 * one is given with an instance of the Oj::Doc as the single yield
 * parameter. If a block is not given then an Oj::Doc instance is returned and
 * must be closed with a call to the #close() method when no longer needed.
 *
 *   @param [String] filename name of file that contains a JSON document
 * @yieldparam [Oj::Doc] doc parsed JSON document
 * @yieldreturn [Object] returns the result of the yield as the result of the
 * method call
 * @example
 *   File.open('array.json', 'w') { |f| f.write('[1,2,3]') }
 *   Oj::Doc.open_file(filename) { |doc| doc.size() }  #=> 4
 *   # or as an alternative
 *   doc = Oj::Doc.open_file(filename)
 *   doc.size()  #=> 4
 *   doc.close()
 *
 * A directory is rejected with an IOError.
 */
static VALUE doc_open_file(VALUE clas, VALUE filename) {
    struct _fileRead fr;
    volatile VALUE   obj;
    int              given = rb_block_given_p();

    fr.path = StringValueCStr(filename);
    // Open in binary mode. On Windows a text mode read translates CRLF into LF
    // so fewer bytes are read than the file size reported by ftell().
    if (0 == (fr.f = fopen(fr.path, "rb"))) {
        rb_raise(rb_eIOError, "%s", strerror(errno));
    }
    fr.json = NULL;
    fr.len  = 0;
    rb_ensure(doc_file_body, (VALUE)&fr, doc_file_close, (VALUE)&fr);
    obj = parse_json(clas, fr.json, fr.len, given);
    // json is owned by the doc and freed by doc_free(); do not free it here.
    RB_GC_GUARD(filename);
    return obj;
}

static size_t esc_strlen(const char *s, size_t len) {
    size_t cnt = len;
    size_t i;

    for (i = 0; i < len; i++) {
        if ('/' == s[i]) {
            cnt++;
        }
    }
    return cnt;
}

static char *append_key(char *p, const char *key, size_t len) {
    size_t i;

    for (i = 0; i < len; i++, p++) {
        if ('/' == key[i]) {
            *p++ = '\\';
        }
        *p = key[i];
    }
    return p;
}

/* Document-method: parse
 * @see Oj::Doc.open
 */

/* @overload where() => String
 *
 * Returns a String that describes the absolute path to the current location
 * in the JSON document.
 */
static VALUE doc_where(VALUE self) {
    Doc doc = self_doc(self);

    if (0 == *doc->where_path || doc->where == doc->where_path) {
        return oj_slash_string;
    } else {
        Leaf  *lp;
        Leaf   leaf;
        size_t size = 3;  // leading / and terminating \0
        VALUE  rpath;
        char  *path;
        char  *p;

        for (lp = doc->where_path; lp <= doc->where; lp++) {
            leaf = *lp;
            if (T_HASH == leaf->parent_type) {
                size += esc_strlen((*lp)->key, (*lp)->key_len) + 1;
            } else if (T_ARRAY == leaf->parent_type) {
                size += ((*lp)->index < 100) ? 3 : 11;
            }
        }
        // The keys come from the JSON, so the path can be larger than the stack.
        rpath = rb_str_new(NULL, size);
        path  = RSTRING_PTR(rpath);
        p     = path;
        for (lp = doc->where_path; lp <= doc->where; lp++) {
            leaf = *lp;
            if (T_HASH == leaf->parent_type) {
                p = append_key(p, (*lp)->key, (*lp)->key_len);
            } else if (T_ARRAY == leaf->parent_type) {
                p = ulong_fill(p, (*lp)->index);
            }
            *p++ = '/';
        }
        *--p = '\0';
        rb_str_set_len(rpath, p - path);

        return rpath;
    }
}

/* @overload where?() => String
 * @deprecated
 * Returns a String that describes the absolute path to the current location
 * in the JSON document.
 */
static VALUE doc_where_q(VALUE self) {
    return doc_where(self);
}

/* @overload path() => String
 *
 * Returns a String that describes the absolute path to the current location
 * in the JSON document.
 */
static VALUE doc_path(VALUE self) {
    return doc_where(self);
}

/* @overload local_key() => String, Fixnum, nil
 *
 * Returns the final key to the current location.
 * @example
 *   Oj::Doc.open('[1,2,3]') { |doc| doc.move('/2'); doc.local_key() } #=> 2
 *   Oj::Doc.open('{"one":3}') { |doc| doc.move('/one'); doc.local_key() }  #=>
 * "one" Oj::Doc.open('[1,2,3]') { |doc| doc.local_key() }
 * #=> nil
 */
static VALUE doc_local_key(VALUE self) {
    Doc            doc = self_doc(self);
    Leaf           leaf;
    volatile VALUE key = Qnil;

    if (NULL == doc->where || NULL == *doc->where) {
        return Qnil;
    }
    leaf = *doc->where;
    if (T_HASH == leaf->parent_type) {
        key = rb_utf8_str_new(leaf->key, (long)leaf->key_len);
    } else if (T_ARRAY == leaf->parent_type) {
        key = LONG2NUM(leaf->index);
    }
    return key;
}

/* @overload home() => nil
 *
 * Moves the document marker or location to the hoot or home position. The
 * same operation can be performed with a Oj::Doc.move('/').
 * @example
 *   Oj::Doc.open('[1,2,3]') { |doc| doc.move('/2'); doc.home(); doc.where? }
 * #=> '/'
 */
static VALUE doc_home(VALUE self) {
    Doc doc = self_doc(self);

    *doc->where_path = doc->data;
    doc->where       = doc->where_path;

    return oj_slash_string;
}

/* @overload type(path=nil) => Class
 *
 * Returns the Class of the data value at the location identified by the path
 * or the current location if the path is nil or not provided. This method
 * does not create the Ruby Object at the location specified so the overhead
 * is low.
 *   @param [String] path path to the location to get the type of if provided
 * @example
 *   Oj::Doc.open('[1,2]') { |doc| doc.type() }	     #=> Array
 *   Oj::Doc.open('[1,2]') { |doc| doc.type('/1') }  #=> Fixnum
 */
static VALUE doc_type(int argc, VALUE *argv, VALUE self) {
    Doc         doc;
    Leaf        leaf;
    const char *path = 0;
    size_t      plen = 0;
    VALUE       type = Qnil;

    if (1 <= argc) {
        path = StringValuePtr(*argv);
        plen = (size_t)RSTRING_LEN(*argv);
    }
    doc = self_doc(self);
    if (0 != (leaf = get_doc_leaf(doc, path, plen))) {
        switch (leaf->rtype) {
        case T_NIL: type = rb_cNilClass; break;
        case T_TRUE: type = rb_cTrueClass; break;
        case T_FALSE: type = rb_cFalseClass; break;
        case T_STRING: type = rb_cString; break;
        case T_FIXNUM: type = rb_cInteger; break;
        case T_FLOAT: type = rb_cFloat; break;
        case T_ARRAY: type = rb_cArray; break;
        case T_HASH: type = rb_cHash; break;
        default: break;
        }
    }
    return type;
}

/* @overload fetch(path=nil,default=nil) => nil, true, false, Fixnum, Float, String, Array,
 * Hash
 *
 * Returns the value at the location identified by the path or the current
 * location if the path is nil or not provided. This method will create and
 * return an Array or Hash if that is the type of Object at the location
 * specified. This is more expensive than navigating to the leaves of the JSON
 * document. If a default is provided that is used if no value if found.
 *   @param [String] path path to the location to get the type of if provided
 * @example
 *   Oj::Doc.open('[1,2]') { |doc| doc.fetch() }      #=> [1, 2]
 *   Oj::Doc.open('[1,2]') { |doc| doc.fetch('/1') }  #=> 1
 */
static VALUE doc_fetch(int argc, VALUE *argv, VALUE self) {
    Doc            doc;
    Leaf           leaf;
    volatile VALUE val  = Qnil;
    const char    *path = 0;
    size_t         plen = 0;

    if (1 <= argc) {
        path = StringValuePtr(*argv);
        plen = (size_t)RSTRING_LEN(*argv);
        if (2 == argc) {
            val = argv[1];
        }
    }
    doc = self_doc(self);
    if (0 != (leaf = get_doc_leaf(doc, path, plen))) {
        val = leaf_value(doc, leaf);
    }
    return val;
}

/* @overload exists?(path) => true, false
 *
 * Returns true if the value at the location identified by the path exists.
 *   @param [String] path path to the location
 * @example
 *   Oj::Doc.open('[1,2]') { |doc| doc.exists?('/1') }  #=> true
 *   Oj::Doc.open('[1,2]') { |doc| doc.exists?('/3') }  #=> false
 */
static VALUE doc_exists(VALUE self, VALUE str) {
    const char *path = StringValuePtr(str);
    size_t      plen = (size_t)RSTRING_LEN(str);
    Doc         doc  = self_doc(self);
    Leaf        leaf;

    if (0 != (leaf = get_doc_leaf(doc, path, plen))) {
        if (NULL != leaf) {
            return Qtrue;
        }
    }
    return Qfalse;
}

/* @overload each_leaf(path=nil) => nil
 *
 * Yields to the provided block for each leaf node with the identified
 * location of the JSON document as the root. The parameter passed to the
 * block on yield is the Doc instance after moving to the child location.
 *   @param [String] path if provided it identified the top of the branch to
 * process the leaves of
 * @yieldparam [Doc] Doc at the child location
 * @example
 *   Oj::Doc.open('[3,[2,1]]') { |doc|
 *       result = {}
 *       doc.each_leaf() { |d| result[d.where?] = d.fetch() }
 *       result
 *   }
 *   #=> ["/1" => 3, "/2/1" => 2, "/2/2" => 1]
 */
static VALUE doc_each_leaf(int argc, VALUE *argv, VALUE self) {
    if (rb_block_given_p()) {
        Leaf        save_path[MAX_STACK];
        Leaf        stack[MAX_STACK];
        Doc         doc;
        const char *path = 0;
        size_t      plen = 0;
        size_t      wlen;

        if (1 <= argc) {
            path = StringValuePtr(*argv);
            plen = (size_t)RSTRING_LEN(*argv);
        }
        doc  = self_doc(self);
        wlen = doc->where - doc->where_path;
        if (0 < wlen) {
            memcpy(save_path, doc->where_path, sizeof(Leaf) * (wlen + 1));
        }
        if (0 != path) {
            const char *end = path + plen;

            if (path < end && '/' == *path) {
                doc->where = doc->where_path;
                path++;
            }
            if (0 != move_step(doc, path, end, 1)) {
                if (0 < wlen) {
                    memcpy(doc->where_path, save_path, sizeof(Leaf) * (wlen + 1));
                }
                doc->where = doc->where_path + wlen;
                return Qnil;
            }
        }
        if (NULL == doc->where || NULL == *doc->where) {
            return Qnil;
        }
        memcpy(stack, doc->where_path, sizeof(Leaf) * (doc->where - doc->where_path + 1));
        each_leaf(doc, self, stack, doc->where - doc->where_path);
        if (0 < wlen) {
            memcpy(doc->where_path, save_path, sizeof(Leaf) * (wlen + 1));
        }
        doc->where = doc->where_path + wlen;
    }
    return Qnil;
}

/* @overload move(path) => nil
 *
 * Moves the document marker to the path specified. The path can an absolute
 * path or a relative path.
 *   @param [String] path path to the location to move to
 * @example
 *   Oj::Doc.open('{"one":[1,2]') { |doc| doc.move('/one/2'); doc.where? }  #=>
 * "/one/2"
 */
static VALUE doc_move(VALUE self, VALUE str) {
    const char *path = StringValuePtr(str);
    const char *end  = path + RSTRING_LEN(str);
    Doc         doc  = self_doc(self);
    int         loc;

    if (path < end && '/' == *path) {
        doc->where = doc->where_path;
        path++;
    }
    if (0 != (loc = move_step(doc, path, end, 1))) {
        VALUE rpath;

        if (NULL == memchr(path, '\0', end - path)) {
            rb_raise(rb_eArgError, "Failed to locate element %d of the path %.*s.", loc, (int)(end - path), path);
        }
        rpath = rb_enc_str_new(path, end - path, rb_enc_get(str));
        RB_GC_GUARD(str);
        rb_raise(rb_eArgError, "Failed to locate element %d of the path %+" PRIsVALUE ".", loc, rpath);
    }
    return Qnil;
}

/* @overload each_child(path=nil) { |doc| ... } => nil
 *
 * Yields to the provided block for each immediate child node with the
 * identified location of the JSON document as the root. The parameter passed
 * to the block on yield is the Doc instance after moving to the child
 * location.
 *   @param [String] path if provided it identified the top of the branch to
 * process the children of
 * @yieldparam [Doc] Doc at the child location
 * @example
 *   Oj::Doc.open('[3,[2,1]]') { |doc|
 *       result = []
 *       doc.each_value('/2') { |doc| result << doc.where? }
 *       result
 *   }
 *   #=> ["/2/1", "/2/2"]
 */
static VALUE doc_each_child(int argc, VALUE *argv, VALUE self) {
    if (rb_block_given_p()) {
        Leaf        save_path[MAX_STACK];
        Doc         doc;
        const char *path = 0;
        size_t      plen = 0;
        size_t      wlen;
        Leaf       *where_orig;

        if (1 <= argc) {
            path = StringValuePtr(*argv);
            plen = (size_t)RSTRING_LEN(*argv);
        }
        doc        = self_doc(self);
        where_orig = doc->where;
        wlen       = doc->where - doc->where_path;
        if (0 < wlen) {
            memcpy(save_path, doc->where_path, sizeof(Leaf) * (wlen + 1));
        }
        if (0 != path) {
            const char *end = path + plen;

            if (path < end && '/' == *path) {
                doc->where = doc->where_path;
                path++;
            }
            if (0 != move_step(doc, path, end, 1)) {
                if (0 < wlen) {
                    memcpy(doc->where_path, save_path, sizeof(Leaf) * (wlen + 1));
                }
                doc->where = where_orig;
                return Qnil;
            }
        }
        if (NULL == doc->where || NULL == *doc->where) {
            return Qnil;
        }
        if (COL_VAL == (*doc->where)->value_type && 0 != (*doc->where)->elements) {
            Leaf first = (*doc->where)->elements->next;
            Leaf e     = first;

            if (MAX_STACK <= (doc->where + 1) - doc->where_path) {
                rb_raise(rb_const_get_at(Oj, rb_intern("DepthError")), "Path too deep. Limit is %d levels.", MAX_STACK);
            }
            doc->where++;
            do {
                *doc->where = e;
                rb_yield(self);
                if (NULL == DATA_PTR(self)) {
                    rb_raise(rb_eIOError, "Document closed.");
                }
                e = e->next;
            } while (e != first);
            doc->where--;
        }
        if (0 < wlen) {
            memcpy(doc->where_path, save_path, sizeof(Leaf) * (wlen + 1));
        }
        doc->where = where_orig;
    }
    return Qnil;
}

/* @overload each_value(path=nil) { |val| ... } => nil
 *
 * Yields to the provided block for each leaf value in the identified location
 * of the JSON document. The parameter passed to the block on yield is the
 * value of the leaf. Only those leaves below the element specified by the
 * path parameter are processed.
 *   @param [String] path if provided it identified the top of the branch to
 * process the leaf values of
 * @yieldparam [Object] val each leaf value
 * @example
 *   Oj::Doc.open('[3,[2,1]]') { |doc|
 *       result = []
 *       doc.each_value() { |v| result << v }
 *       result
 *   }
 *   #=> [3, 2, 1]
 *
 *   Oj::Doc.open('[3,[2,1]]') { |doc|
 *       result = []
 *       doc.each_value('/2') { |v| result << v }
 *       result
 *   }
 *   #=> [2, 1]
 */
static VALUE doc_each_value(int argc, VALUE *argv, VALUE self) {
    if (rb_block_given_p()) {
        Doc         doc;
        const char *path = 0;
        size_t      plen = 0;
        Leaf        leaf;

        if (1 <= argc) {
            path = StringValuePtr(*argv);
            plen = (size_t)RSTRING_LEN(*argv);
        }
        doc = self_doc(self);
        if (0 != (leaf = get_doc_leaf(doc, path, plen))) {
            each_value(doc, leaf, self);
        }
    }
    return Qnil;
}

/* @overload dump(path, filename)
 *
 * Dumps the document or nodes to a new JSON document. It uses the default
 * options for generating the JSON.
 *   @param path [String] if provided it identified the top of the branch to
 * dump to JSON
 *   @param filename [String] if provided it is the filename to write the output
 * to
 * @example
 *   Oj::Doc.open('[3,[2,1]]') { |doc|
 *       doc.dump('/2')
 *   }
 *   #=> "[2,1]"
 */
static VALUE doc_dump(int argc, VALUE *argv, VALUE self) {
    Doc         doc;
    Leaf        leaf;
    const char *path     = 0;
    size_t      plen     = 0;
    const char *filename = 0;

    if (1 <= argc) {
        if (Qnil != *argv) {
            StringValue(*argv);
        }
        if (2 <= argc) {
            filename = StringValueCStr(argv[1]);
        }
        if (Qnil != *argv) {
            path = RSTRING_PTR(*argv);
            plen = (size_t)RSTRING_LEN(*argv);
        }
    }
    doc = self_doc(self);
    if (0 != (leaf = get_doc_leaf(doc, path, plen))) {
        volatile VALUE rjson;

        if (0 == filename) {
            rjson = oj_dump_leaf_to_str(leaf, &oj_default_options);
        } else {
            oj_write_leaf_to_file(leaf, filename, &oj_default_options);
            rjson = Qnil;
        }
        return rjson;
    }
    return Qnil;
}

/* @overload size() => Fixnum
 *
 * Returns the number of nodes in the JSON document where a node is any one of
 * the basic JSON components.
 * @return Returns the size of the JSON document.
 * @example
 *   Oj::Doc.open('[1,2,3]') { |doc| doc.size() }  #=> 4
 */
static VALUE doc_size(VALUE self) {
    return ULONG2NUM(self_doc(self)->size);
}

/* @overload close() => nil
 *
 * Closes an open document. No further calls to the document will be valid
 * after closing.
 * @example
 *   doc = Oj::Doc.open('[1,2,3]')
 *   doc.size()  #=> 4
 *   doc.close()
 */
static VALUE doc_close(VALUE self) {
    Doc doc = self_doc(self);

    rb_gc_unregister_address(&doc->self);
    DATA_PTR(doc->self) = NULL;
    if (0 != doc) {
        doc_free(doc);
    }
    return Qnil;
}
#if 0
// hack to keep the doc generator happy
Oj = rb_define_module("Oj");
#endif

static VALUE doc_not_implemented(VALUE self) {
    rb_raise(rb_eNotImpError, "Not implemented.");
    return Qnil;
}

/* Document-class: Oj::Doc
 *
 * The Doc class is used to parse and navigate a JSON document. The model it
 * employs is that of a document that while open can be navigated and values
 * extracted. Once the document is closed the document can not longer be
 * accessed. This allows the parsing and data extraction to be extremely fast
 * compared to other JSON parses.
 *
 * An Oj::Doc class is not created directly but the _open()_ class method is
 * used to open a document and the yield parameter to the block of the #open()
 * call is the Doc instance. The Doc instance can be moved across, up, and
 * down the JSON document. At each element the data associated with the
 * element can be extracted. It is also possible to just provide a path to the
 * data to be extracted and retrieve the data in that manner.
 *
 * For many of the methods a path is used to describe the location of an
 * element. Paths follow a subset of the XPath syntax. The slash ('/')
 * character is the separator. Each step in the path identifies the next
 * branch to take through the document. A JSON object will expect a key string
 * while an array will expect a positive index. A .. step indicates a move up
 * the JSON document.
 *
 * @example
 *   json = %{[
 *     {
 *       "one"   : 1,
 *       "two"   : 2
 *     },
 *     {
 *       "three" : 3,
 *       "four"  : 4
 *     }
 *   ]}
 *   # move and get value
 *   Oj::Doc.open(json) do |doc|
 *     doc.move('/1/two')
 *     # doc location is now at the 'two' element of the hash that is the first
 * element of the array. doc.fetch() end
 *   #=> 2
 *
 *   # Now try again using a path to Oj::Doc.fetch() directly and not using a
 * block. doc = Oj::Doc.open(json) doc.fetch('/2/three')  #=> 3 doc.close()
 */
void oj_init_doc(void) {
    oj_doc_class = rb_define_class_under(Oj, "Doc", rb_cObject);
    rb_gc_register_address(&oj_doc_class);
    rb_undef_alloc_func(oj_doc_class);
    rb_define_singleton_method(oj_doc_class, "open", doc_open, 1);
    rb_define_singleton_method(oj_doc_class, "open_file", doc_open_file, 1);
    rb_define_singleton_method(oj_doc_class, "parse", doc_open, 1);
    rb_define_method(oj_doc_class, "where?", doc_where_q, 0);
    rb_define_method(oj_doc_class, "where", doc_where, 0);
    rb_define_method(oj_doc_class, "path", doc_path, 0);
    rb_define_method(oj_doc_class, "local_key", doc_local_key, 0);
    rb_define_method(oj_doc_class, "home", doc_home, 0);
    rb_define_method(oj_doc_class, "type", doc_type, -1);
    rb_define_method(oj_doc_class, "fetch", doc_fetch, -1);
    rb_define_method(oj_doc_class, "exists?", doc_exists, 1);
    rb_define_method(oj_doc_class, "each_leaf", doc_each_leaf, -1);
    rb_define_method(oj_doc_class, "move", doc_move, 1);
    rb_define_method(oj_doc_class, "each_child", doc_each_child, -1);
    rb_define_method(oj_doc_class, "each_value", doc_each_value, -1);
    rb_define_method(oj_doc_class, "dump", doc_dump, -1);
    rb_define_method(oj_doc_class, "size", doc_size, 0);
    rb_define_method(oj_doc_class, "close", doc_close, 0);

    rb_define_method(oj_doc_class, "clone", doc_not_implemented, 0);
    rb_define_method(oj_doc_class, "dup", doc_not_implemented, 0);

    // let a quarter of the smallest stack be used only
    parse_stack_limit = smallest_stack_size() / 4;
}
