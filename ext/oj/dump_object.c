// Copyright (c) 2012, 2017 Peter Ohler. All rights reserved.
// Licensed under the MIT License. See LICENSE file in the project root for license details.

#include <math.h>

#include "dump.h"
#include "mem.h"
#include "odd.h"
#include "trace.h"

#define OJ_INFINITY (1.0 / 0.0)

static const char hex_chars[17] = "0123456789abcdef";

static void dump_obj_attrs(VALUE obj, VALUE clas, slot_t id, int depth, Out out);

// An odd class is dumped as {"^O":class,...} and is rebuilt with a create
// function when loaded so there is no place to put a "^i" circular id on it.
// Registering it in the circular cache would consume an id that is never
// written and any later occurrence would then be dumped as a "^r" that refers
// to nothing. Instead dump odd classes in full each time they are encountered
// just like Time, Rational, and Complex are.
static void dump_circular_obj(VALUE obj, VALUE clas, int depth, Out out) {
    if (NULL != oj_get_odd(clas)) {
        dump_obj_attrs(obj, clas, 0, depth, out);
    } else {
        long id = oj_check_circular(obj, out);

        if (0 <= id) {
            dump_obj_attrs(obj, clas, id, depth, out);
        }
    }
}

static void dump_time(VALUE obj, Out out) {
    switch (out->opts->time_format) {
    case RubyTime:
    case XmlTime: oj_dump_xml_time(obj, out); break;
    case UnixZTime: oj_dump_time(obj, out, 1); break;
    case UnixTime:
    default: oj_dump_time(obj, out, 0); break;
    }
}

static void dump_data(VALUE obj, int depth, Out out, bool as_ok) {
    VALUE clas = rb_obj_class(obj);

    if (rb_cTime == clas) {
        assure_size(out, 6);
        APPEND_CHARS(out->cur, "{\"^t\":", 6);
        dump_time(obj, out);
        *out->cur++ = '}';
        *out->cur   = '\0';
    } else {
        if (oj_bigdecimal_class == clas) {
            VALUE       rstr = oj_safe_string_convert(obj);
            const char *str  = RSTRING_PTR(rstr);
            size_t      len  = RSTRING_LEN(rstr);

            if (No != out->opts->bigdec_as_num) {
                oj_dump_raw(str, len, out);
            } else if (0 == strcasecmp("Infinity", str)) {
                str = oj_nan_str(obj, out->opts->dump_opts.nan_dump, out->opts->mode, true, false, &len);
                oj_dump_raw(str, len, out);
            } else if (0 == strcasecmp("-Infinity", str)) {
                str = oj_nan_str(obj, out->opts->dump_opts.nan_dump, out->opts->mode, false, false, &len);
                oj_dump_raw(str, len, out);
            } else {
                oj_dump_cstr(str, len, 0, 0, out);
            }
            RB_GC_GUARD(rstr);
        } else {
            dump_circular_obj(obj, clas, depth, out);
        }
    }
}

static void dump_obj(VALUE obj, int depth, Out out, bool as_ok) {
    VALUE clas = rb_obj_class(obj);

    if (oj_bigdecimal_class == clas) {
        VALUE       rstr = oj_safe_string_convert(obj);
        const char *str  = RSTRING_PTR(rstr);
        size_t      len  = RSTRING_LEN(rstr);

        if (0 == strcasecmp("Infinity", str)) {
            str = oj_nan_str(obj, out->opts->dump_opts.nan_dump, out->opts->mode, true, false, &len);
            oj_dump_raw(str, len, out);
        } else if (0 == strcasecmp("-Infinity", str)) {
            str = oj_nan_str(obj, out->opts->dump_opts.nan_dump, out->opts->mode, false, false, &len);
            oj_dump_raw(str, len, out);
        } else {
            oj_dump_raw(str, len, out);
        }
        RB_GC_GUARD(rstr);
    } else {
        dump_circular_obj(obj, clas, depth, out);
    }
}

static void dump_class(VALUE obj, int depth, Out out, bool as_ok) {
    VALUE       cname = oj_class_name(rb_class_real(obj));
    const char *s     = RSTRING_PTR(cname);
    size_t      len   = strlen(s);

    assure_size(out, 6);
    APPEND_CHARS(out->cur, "{\"^c\":", 6);
    oj_dump_cstr(s, len, 0, 0, out);
    RB_GC_GUARD(cname);
    *out->cur++ = '}';
    *out->cur   = '\0';
}

static void dump_array_class(VALUE a, VALUE clas, int depth, Out out) {
    size_t size;
    size_t i;
    size_t cnt;
    int    d2 = depth + 1;
    long   id = oj_check_circular(a, out);

    if (id < 0) {
        return;
    }
    if (Qundef != clas && rb_cArray != clas && ObjectMode == out->opts->mode) {
        dump_obj_attrs(a, clas, 0, depth, out);
        return;
    }
    cnt         = RARRAY_LEN(a);
    *out->cur++ = '[';
    if (0 < id) {
        assure_size(out, d2 * out->indent + 16);
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"^i", 3);
        dump_ulong(id, out);
        *out->cur++ = '"';
    }
    size = 2;
    assure_size(out, 2);
    if (0 == cnt) {
        *out->cur++ = ']';
    } else {
        if (0 < id) {
            *out->cur++ = ',';
        }
        if (out->opts->dump_opts.use) {
            size = d2 * out->opts->dump_opts.indent_size + out->opts->dump_opts.array_size + 1;
        } else {
            size = d2 * out->indent + 2;
        }
        assure_size(out, size * cnt);
        // Dumping an element can call Ruby code that changes the array so the
        // length is checked again on each pass.
        for (i = 0; i < (size_t)RARRAY_LEN(a); i++) {
            if (0 < i) {
                *out->cur++ = ',';
            }
            if (out->opts->dump_opts.use) {
                assure_size(out, size);
                if (0 < out->opts->dump_opts.array_size) {
                    APPEND_CHARS(out->cur, out->opts->dump_opts.array_nl, out->opts->dump_opts.array_size);
                }
                if (0 < out->opts->dump_opts.indent_size) {
                    int i;
                    for (i = d2; 0 < i; i--) {
                        APPEND_CHARS(out->cur, out->opts->dump_opts.indent_str, out->opts->dump_opts.indent_size);
                    }
                }
            } else {
                fill_indent(out, d2);
            }
            oj_dump_obj_val(RARRAY_AREF(a, i), d2, out);
        }
        size = indent_len(out, depth, out->opts->dump_opts.array_size) + 1;
        assure_size(out, size);
        if (out->opts->dump_opts.use) {
            // printf("*** d2: %u  indent: %u '%s'\n", d2, out->opts->dump_opts->indent_size,
            // out->opts->dump_opts->indent);
            if (0 < out->opts->dump_opts.array_size) {
                APPEND_CHARS(out->cur, out->opts->dump_opts.array_nl, out->opts->dump_opts.array_size);
            }
            if (0 < out->opts->dump_opts.indent_size) {
                int i;

                for (i = depth; 0 < i; i--) {
                    APPEND_CHARS(out->cur, out->opts->dump_opts.indent_str, out->opts->dump_opts.indent_size);
                }
            }
        } else {
            fill_indent(out, depth);
        }
        *out->cur++ = ']';
    }
    *out->cur = '\0';
}

static void dump_array(VALUE obj, int depth, Out out, bool as_ok) {
    dump_array_class(obj, rb_obj_class(obj), depth, out);
}

static void dump_str_class(VALUE obj, VALUE clas, int depth, Out out) {
    if (Qundef != clas && rb_cString != clas) {
        dump_obj_attrs(obj, clas, 0, depth, out);
    } else {
        const char *s;
        size_t      len;
        char        s1;

        obj = oj_str_to_utf8(obj);
        s   = RSTRING_PTR(obj);
        len = RSTRING_LEN(obj);
        s1  = s[1];

        oj_dump_cstr(s, len, 0, (':' == *s || ('^' == *s && ('r' == s1 || 'i' == s1))), out);
        RB_GC_GUARD(obj);
    }
}

static void dump_str(VALUE obj, int depth, Out out, bool as_ok) {
    dump_str_class(obj, rb_obj_class(obj), depth, out);
}

static void dump_sym(VALUE obj, int depth, Out out, bool as_ok) {
    VALUE s = oj_str_to_utf8(rb_sym2str(obj));

    oj_dump_cstr(RSTRING_PTR(s), RSTRING_LEN(s), 1, 0, out);
    RB_GC_GUARD(s);
}

// Load can take a key of ^ and one of these letters, or any key that starts
// with ^#, for one of the keys oj writes (see hat_cstr, hat_num and hat_value
// in object.c), so such a key is written as a pair.
static bool caret_key_needs_pair(Out out, VALUE key) {
    const char *s   = RSTRING_PTR(key);
    const char *end = s + RSTRING_LEN(key);
    char        c[3];
    int         n = 0;

    if ('^' != *s && '\0' != *s) {
        return false;
    }
    // The key as written, without the NUL bytes that omit_null_byte drops.
    for (; s < end && n < 3; s++) {
        if ('\0' != *s || !out->opts->dump_opts.omit_null_byte) {
            c[n++] = *s;
        }
    }
    if (n < 2 || '^' != *c) {
        return false;
    }
    if (2 == n) {
        return NULL != memchr("oOmsctiu", c[1], 8);
    }
    return '#' == c[1];
}

static int hash_cb(VALUE key, VALUE value, VALUE ov) {
    Out  out   = (Out)ov;
    int  depth = out->depth;
    long size  = depth * out->indent + 1;

    if (dump_ignore(out->opts, value)) {
        return ST_CONTINUE;
    }
    if (out->omit_nil && Qnil == value) {
        return ST_CONTINUE;
    }
    if (NULL != out->opts->dump_opts.only || NULL != out->opts->dump_opts.except) {
        if (oj_key_skip(key, out->opts->dump_opts.only, out->opts->dump_opts.except)) {
            return ST_CONTINUE;
        }
    }
    assure_size(out, size);
    fill_indent(out, depth);
    switch (rb_type(key)) {
    case T_SYMBOL:
        dump_sym(key, 0, out, false);
        *out->cur++ = ':';
        oj_dump_obj_val(value, depth, out);
        break;

    case T_STRING:
        // The key is checked and written as UTF-8, so a key in another
        // encoding is seen as the text it encodes. A key that reads "^o" only
        // after the conversion would otherwise be written as a bare key and
        // load would take it for one of oj's own.
        key = oj_str_to_utf8(key);
        if (!caret_key_needs_pair(out, key)) {
            dump_str_class(key, Qundef, depth, out);
            *out->cur++ = ':';
            oj_dump_obj_val(value, depth, out);
            break;
        }
        // fall through
    default: {
        int     d2 = depth + 1;
        long    s2 = size + out->indent + 1;
        int     i;
        int     started = 0;
        uint8_t b;
        bool    str_key = T_STRING == rb_type(key);

        assure_size(out, s2 + 20);
        // The ^ of a pair for a String key is escaped so that load can tell it
        // from the pairs older versions wrote and treat the key as a String key.
        if (str_key) {
            APPEND_CHARS(out->cur, "\"\\u005e#", 8);
        } else {
            APPEND_CHARS(out->cur, "\"^#", 3);
        }
        out->hash_cnt++;
        for (i = 28; 0 <= i; i -= 4) {
            b = (uint8_t)((out->hash_cnt >> i) & 0x0000000F);
            if ('\0' != b) {
                started = 1;
            }
            if (started) {
                *out->cur++ = hex_chars[b];
            }
        }
        APPEND_CHARS(out->cur, "\":[", 3);
        fill_indent(out, d2);
        if (str_key) {
            dump_str_class(key, Qundef, d2, out);
        } else {
            oj_dump_obj_val(key, d2, out);
        }
        assure_size(out, s2);
        *out->cur++ = ',';
        fill_indent(out, d2);
        oj_dump_obj_val(value, d2, out);
        assure_size(out, size);
        fill_indent(out, depth);
        *out->cur++ = ']';
    }
    }
    out->depth  = depth;
    *out->cur++ = ',';
    RB_GC_GUARD(key);

    return ST_CONTINUE;
}

static void dump_hash_class(VALUE obj, VALUE clas, int depth, Out out) {
    int    cnt;
    size_t size;

    if (Qundef != clas && rb_cHash != clas) {
        dump_obj_attrs(obj, clas, 0, depth, out);
        return;
    }
    cnt  = (int)RHASH_SIZE(obj);
    size = depth * out->indent + 2;
    assure_size(out, 2);
    if (0 == cnt) {
        APPEND_CHARS(out->cur, "{}", 2);
    } else {
        long id = oj_check_circular(obj, out);

        if (0 > id) {
            return;
        }
        *out->cur++ = '{';
        if (0 < id) {
            assure_size(out, size + 16);
            fill_indent(out, depth + 1);
            APPEND_CHARS(out->cur, "\"^i\":", 5);
            dump_ulong(id, out);
            *out->cur++ = ',';
        }
        out->depth = depth + 1;
        rb_hash_foreach(obj, hash_cb, (VALUE)out);
        if (',' == *(out->cur - 1)) {
            out->cur--;  // backup to overwrite last comma
        }
        if (!out->opts->dump_opts.use) {
            assure_size(out, size);
            fill_indent(out, depth);
        } else {
            size = depth * out->opts->dump_opts.indent_size + out->opts->dump_opts.hash_size + 1;
            assure_size(out, size);
            if (0 < out->opts->dump_opts.hash_size) {
                APPEND_CHARS(out->cur, out->opts->dump_opts.hash_nl, out->opts->dump_opts.hash_size);
            }
            if (0 < out->opts->dump_opts.indent_size) {
                int i;

                for (i = depth; 0 < i; i--) {
                    APPEND_CHARS(out->cur, out->opts->dump_opts.indent_str, out->opts->dump_opts.indent_size);
                }
            }
        }
        *out->cur++ = '}';
    }
    *out->cur = '\0';
}

static int dump_attr_cb(ID key, VALUE value, VALUE ov) {
    Out         out   = (Out)ov;
    int         depth = out->depth;
    size_t      size  = depth * out->indent + 1;
    const char *attr  = rb_id2name(key);

    if (dump_ignore(out->opts, value)) {
        return ST_CONTINUE;
    }
    if (out->omit_nil && Qnil == value) {
        return ST_CONTINUE;
    }
    // Some exceptions such as NoMethodError have an invisible attribute where
    // the key name is NULL. Not an empty string but NULL.
    if (NULL == attr) {
        attr = "";
    } else if (Yes == out->opts->ignore_under && '@' == *attr && '_' == attr[1]) {
        return ST_CONTINUE;
    }
    if ('@' != *attr && (0 == strcmp("bt", attr) || 0 == strcmp("mesg", attr) || 0 == strcmp("bt_locations", attr))) {
        return ST_CONTINUE;
    }
    assure_size(out, size);
    fill_indent(out, depth);
    if ('@' == *attr) {
        attr++;
        oj_dump_cstr(attr, strlen(attr), 0, 0, out);
    } else {
        char buf[32];

        *buf = '~';
        strncpy(buf + 1, attr, sizeof(buf) - 2);
        buf[sizeof(buf) - 1] = '\0';
        oj_dump_cstr(buf, strlen(buf), 0, 0, out);
    }
    *out->cur++ = ':';
    oj_dump_obj_val(value, depth, out);
    out->depth  = depth;
    *out->cur++ = ',';

    return ST_CONTINUE;
}

static void dump_hash(VALUE obj, int depth, Out out, bool as_ok) {
    dump_hash_class(obj, rb_obj_class(obj), depth, out);
}

static void dump_odd(VALUE obj, Odd odd, VALUE clas, int depth, Out out) {
    ID            *idp;
    AttrGetFunc   *fp;
    volatile VALUE v;
    const char    *name;
    size_t         size;
    int            d2 = depth + 1;

    assure_size(out, 2);
    *out->cur++ = '{';
    if (Qundef != clas) {
        VALUE       cname      = oj_class_name(clas);
        const char *class_name = RSTRING_PTR(cname);
        int         clen       = (int)strlen(class_name);

        size = d2 * out->indent + clen + 10;
        assure_size(out, size);
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"^O\":", 5);
        oj_dump_cstr(class_name, clen, 0, 0, out);
        RB_GC_GUARD(cname);
        *out->cur++ = ',';
    }
    if (odd->raw) {
        v = rb_funcall(obj, *odd->attrs, 0);
        if (Qundef == v || T_STRING != rb_type(v)) {
            rb_raise(rb_eEncodingError, "Invalid type for raw JSON.");
        } else {
            size_t      len  = RSTRING_LEN(v);
            const char *name = *odd->attr_names;
            size_t      nlen = strlen(name);

            size = len + d2 * out->indent + nlen + 10;
            assure_size(out, size);
            fill_indent(out, d2);
            *out->cur++ = '"';
            APPEND_CHARS(out->cur, name, nlen);
            APPEND_CHARS(out->cur, "\":", 2);
            APPEND_CHARS(out->cur, RSTRING_PTR(v), len);
            *out->cur = '\0';
            RB_GC_GUARD(v);
        }
    } else {
        size = d2 * out->indent + 1;
        for (idp = odd->attrs, fp = odd->attrFuncs; 0 != *idp; idp++, fp++) {
            size_t nlen;

            assure_size(out, size);
            name = odd->attr_names[idp - odd->attrs];
            nlen = strlen(name);
            if (NULL != *fp) {
                v = (*fp)(obj);
            } else if (0 == strchr(name, '.')) {
                v = rb_funcall(obj, *idp, 0);
            } else {
                const char *n = name;
                const char *end;
                ID          i;

                v = obj;
                while (0 != (end = strchr(n, '.'))) {
                    i = rb_intern2(n, end - n);
                    v = rb_funcall(v, i, 0);
                    n = end + 1;
                }
                i = rb_intern(n);
                v = rb_funcall(v, i, 0);
            }
            fill_indent(out, d2);
            oj_dump_cstr(name, nlen, 0, 0, out);
            *out->cur++ = ':';
            oj_dump_obj_val(v, d2, out);
            assure_size(out, 2);
            *out->cur++ = ',';
        }
        out->cur--;
    }
    *out->cur++ = '}';
    *out->cur   = '\0';
}

// The loader rebuilds a built-in Regexp from its source as UTF-8 and its
// options. Verify that a non-UTF-8 Regexp can actually be encoded as UTF-8 and
// compiled back (this also rejects uninitialized Regexps, whose encoding is
// ASCII-8BIT and whose source/options raise TypeError). For US-ASCII Regexps,
// only run the check when the regexp has fixed encoding (e.g., via \p{...} or
// Regexp::FIXEDENCODING, which can fail to compile as UTF-8) or when the source
// contains a hex, meta, control, or octal escape (\x, \M, \c, \C, \2, \3) that
// can denote a byte invalid in UTF-8, avoiding recompiling common regexps like
// /\A\d+\z/.
// rb_str_encode() is used instead of oj_str_to_utf8() so ASCII-only sources
// like /\x82\xa0/s are checked as UTF-8 and non-ASCII binary bytes like "\xff"
// fail conversion rather than being passed through unchanged.
static bool has_byte_escape(VALUE src) {
    const char *s   = RSTRING_PTR(src);
    const char *end = s + RSTRING_LEN(src);

    while (s < end) {
        if ('\\' == *s++) {
            if (s >= end) {
                break;
            }
            switch (*s++) {
            case 'x':
            case 'M':
            case 'c':
            case 'C':
            case '2':
            case '3': return true;
            default: break;
            }
        }
    }
    return false;
}

static VALUE check_regexp_cb(VALUE obj) {
    VALUE src = rb_funcall(obj, rb_intern("source"), 0);
    VALUE opts;

    StringValue(src);
    if (oj_usascii_encoding_index == RB_ENCODING_GET(obj) && !has_byte_escape(src) &&
        !RTEST(rb_funcall(obj, rb_intern("fixed_encoding?"), 0))) {
        return Qtrue;
    }
    opts = rb_funcall(obj, rb_intern("options"), 0);
    src  = rb_str_encode(src, rb_enc_from_encoding(oj_utf8_encoding), 0, Qnil);
    rb_funcall(rb_cRegexp, oj_new_id, 2, src, opts);
    return Qtrue;
}

static VALUE check_regexp_rescue(VALUE arg, VALUE err) {
    return Qfalse;
}

static bool regexp_dumpable(VALUE obj) {
    if (oj_utf8_encoding_index == RB_ENCODING_GET(obj)) {
        return true;
    }
    return Qtrue == rb_rescue2(check_regexp_cb, obj, check_regexp_rescue, Qnil, rb_eStandardError, (VALUE)0);
}

static bool is_decimal_number(const char *s, size_t len) {
    const char *end = s + len;

    if (s < end && '-' == *s) {
        s++;
    }
    if (s >= end || *s < '0' || '9' < *s) {
        return false;
    }
    while (s < end && '0' <= *s && *s <= '9') {
        s++;
    }
    if (s < end && '.' == *s) {
        s++;
        if (s >= end || *s < '0' || '9' < *s) {
            return false;
        }
        while (s < end && '0' <= *s && *s <= '9') {
            s++;
        }
    }
    if (s < end && ('e' == *s || 'E' == *s)) {
        s++;
        if (s < end && ('+' == *s || '-' == *s)) {
            s++;
        }
        if (s >= end || *s < '0' || '9' < *s) {
            return false;
        }
        while (s < end && '0' <= *s && *s <= '9') {
            s++;
        }
    }
    return s == end;
}

static bool float_part_dumpable(VALUE obj, Out out) {
    char   buf[64];
    double d = rb_num2dbl(obj);
    size_t cnt;

    if (0.0 == d || OJ_INFINITY == d || -OJ_INFINITY == d || isnan(d) || 0 == out->opts->float_prec) {
        return true;
    }
    if (-9223372036854775808.0 <= d && d < 9223372036854775808.0 && d == (double)(long long int)d) {
        return true;
    }
    cnt = oj_dump_float_printf(buf, sizeof(buf), obj, d, out->opts->float_fmt);
    return is_decimal_number(buf, cnt);
}

static bool complex_part_dumpable(VALUE part, Out out) {
    switch (rb_type(part)) {
    case T_FIXNUM:
    case T_BIGNUM:
    case T_RATIONAL: return true;
    case T_FLOAT: return float_part_dumpable(part, out);
    default:
        if (oj_bigdecimal_class == rb_obj_class(part)) {
            return Qtrue == rb_funcall(part, rb_intern("finite?"), 0);
        }
        return false;
    }
}

// The loader rebuilds a built-in Complex via Complex(real, imag). Fall back to
// {"^o":"Complex"} when either part is not an Integer, Rational, finite
// BigDecimal, or a Float formatted as a single complete decimal number, so
// values like BigDecimal('NaN'), custom Numeric subclasses, or float formats
// like '%a' / '%g.' do not make the document unreadable.
static bool complex_dumpable(VALUE obj, Out out) {
    return complex_part_dumpable(rb_funcall(obj, rb_intern("real"), 0), out) &&
           complex_part_dumpable(rb_funcall(obj, rb_intern("imag"), 0), out);
}

static void dump_obj_attrs(VALUE obj, VALUE clas, slot_t id, int depth, Out out) {
    size_t size = 0;
    int    d2   = depth + 1;
    int    type = rb_type(obj);
    Odd    odd;

    if (0 != (odd = oj_get_odd(clas))) {
        if ((T_REGEXP != type || !oj_is_builtin_regexp_odd(odd) || regexp_dumpable(obj)) &&
            (T_COMPLEX != type || !oj_is_builtin_complex_odd(odd) || complex_dumpable(obj, out))) {
            dump_odd(obj, odd, clas, depth + 1, out);
            return;
        }
    }
    assure_size(out, 2);
    *out->cur++ = '{';
    if (Qundef != clas) {
        VALUE       cname      = oj_class_name(clas);
        const char *class_name = RSTRING_PTR(cname);
        int         clen       = (int)strlen(class_name);

        assure_size(out, d2 * out->indent + clen + 10);
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"^o\":", 5);
        oj_dump_cstr(class_name, clen, 0, 0, out);
        RB_GC_GUARD(cname);
    }
    if (0 < id) {
        assure_size(out, d2 * out->indent + 16);
        *out->cur++ = ',';
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"^i\":", 5);
        dump_ulong(id, out);
    }
    switch (type) {
    case T_STRING:
        assure_size(out, d2 * out->indent + 14);
        *out->cur++ = ',';
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"self\":", 7);
        dump_str_class(obj, Qundef, depth + 1, out);
        break;
    case T_ARRAY:
        assure_size(out, d2 * out->indent + 14);
        *out->cur++ = ',';
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"self\":", 7);
        dump_array_class(obj, Qundef, depth + 1, out);
        break;
    case T_HASH:
        assure_size(out, d2 * out->indent + 14);
        *out->cur++ = ',';
        fill_indent(out, d2);
        APPEND_CHARS(out->cur, "\"self\":", 7);
        dump_hash_class(obj, Qundef, depth + 1, out);
        break;
    default: break;
    }
    {
        int cnt = (int)rb_ivar_count(obj);

        if (Qundef != clas && 0 < cnt) {
            *out->cur++ = ',';
        }
        if (0 == cnt && Qundef == clas) {
            // Might be something special like an Enumerable.
            if (Qtrue == rb_obj_is_kind_of(obj, oj_enumerable_class)) {
                out->cur--;
                oj_dump_obj_val(rb_funcall(obj, rb_intern("entries"), 0), depth, out);
                return;
            }
        }
        out->depth = depth + 1;
        rb_ivar_foreach(obj, dump_attr_cb, (VALUE)out);
        if (',' == *(out->cur - 1)) {
            out->cur--;  // backup to overwrite last comma
        }
        if (rb_obj_is_kind_of(obj, rb_eException)) {
            volatile VALUE rv;

            if (',' != *(out->cur - 1)) {
                *out->cur++ = ',';
            }
            // message
            assure_size(out, size);
            fill_indent(out, d2);
            oj_dump_cstr("~mesg", 5, 0, 0, out);
            *out->cur++ = ':';
            rv          = rb_funcall2(obj, rb_intern("message"), 0, 0);
            oj_dump_obj_val(rv, d2, out);
            assure_size(out, 2);
            *out->cur++ = ',';
            // backtrace
            assure_size(out, size);
            fill_indent(out, d2);
            oj_dump_cstr("~bt", 3, 0, 0, out);
            *out->cur++ = ':';
            rv          = rb_funcall2(obj, rb_intern("backtrace"), 0, 0);
            oj_dump_obj_val(rv, d2, out);
            assure_size(out, 2);
        }
        out->depth = depth;
    }
    fill_indent(out, depth);
    assure_size(out, 2);
    *out->cur++ = '}';
    *out->cur   = '\0';
}

static void dump_regexp(VALUE obj, int depth, Out out, bool as_ok) {
    dump_obj_attrs(obj, rb_obj_class(obj), 0, depth, out);
}

static void dump_struct(VALUE obj, int depth, Out out, bool as_ok) {
    VALUE       clas       = rb_obj_class(obj);
    VALUE       cname      = oj_class_name(clas);
    const char *class_name = RSTRING_PTR(cname);
    size_t      i;
    int         d2       = depth + 1;
    int         d3       = d2 + 1;
    size_t      len      = strlen(class_name);
    size_t      size     = d2 * out->indent + d3 * out->indent + 10 + len;
    char        circular = out->opts->circular;

    assure_size(out, size);
    *out->cur++ = '{';
    fill_indent(out, d2);
    APPEND_CHARS(out->cur, "\"^u\":[", 6);
    if ('#' == *class_name) {
        VALUE  ma  = rb_struct_s_members(clas);
        size_t cnt = RARRAY_LEN(ma);

        *out->cur++ = '[';
        for (i = 0; i < cnt; i++) {
            if (0 < i) {
                assure_size(out, 1);
                *out->cur++ = ',';
            }
            dump_str_class(rb_sym2str(RARRAY_AREF(ma, i)), Qundef, 0, out);
        }
        if (2 == cnt && rb_obj_is_kind_of(obj, rb_cRange)) {
            assure_size(out, 8);
            APPEND_CHARS(out->cur, ",\"excl\"", 7);
        }
        *out->cur++ = ']';
    } else {
        fill_indent(out, d3);
        *out->cur++ = '"';
        APPEND_CHARS(out->cur, class_name, len);
        *out->cur++ = '"';
    }
    RB_GC_GUARD(cname);
    *out->cur++ = ',';
    size        = d3 * out->indent + 2;
#ifdef RSTRUCT_LEN
    {
        VALUE v;
        int   cnt;

#if RSTRUCT_LEN_RETURNS_INTEGER_OBJECT
        cnt = (int)NUM2LONG(RSTRUCT_LEN(obj));
#else   // RSTRUCT_LEN_RETURNS_INTEGER_OBJECT
        cnt = (int)RSTRUCT_LEN(obj);
#endif  // RSTRUCT_LEN_RETURNS_INTEGER_OBJECT

        if (rb_cRange == clas) {
            out->opts->circular = 'n';
        }
        for (i = 0; i < (size_t)cnt; i++) {
            v = RSTRUCT_GET(obj, (int)i);
            if (dump_ignore(out->opts, v)) {
                v = Qnil;
            }
            assure_size(out, size);
            fill_indent(out, d3);
            oj_dump_obj_val(v, d3, out);
            *out->cur++ = ',';
        }
        if (2 == cnt && rb_obj_is_kind_of(obj, rb_cRange)) {
            VALUE beg;
            VALUE end;
            int   excl;

            rb_range_values(obj, &beg, &end, &excl);
            assure_size(out, size);
            fill_indent(out, d3);
            oj_dump_obj_val(excl ? Qtrue : Qfalse, d3, out);
            *out->cur++ = ',';
        }
    }
#else
    {
        // This is a bit risky as a struct in C ruby is not the same as a Struct
        // class in interpreted Ruby so length() may not be defined.
        int slen = FIX2INT(rb_funcall2(obj, oj_length_id, 0, 0));

        if (rb_cRange == clas) {
            out->opts->circular = 'n';
        }
        for (i = 0; i < slen; i++) {
            assure_size(out, size);
            fill_indent(out, d3);
            if (dump_ignore(out->opts, v)) {
                v = Qnil;
            }
            oj_dump_obj_val(rb_struct_aref(obj, INT2FIX(i)), d3, out, 0, 0, true);
            *out->cur++ = ',';
        }
    }
#endif
    out->opts->circular = circular;
    out->cur--;
    assure_size(out, 3);
    APPEND_CHARS(out->cur, "]}", 2);
    *out->cur = '\0';
}

static void dump_complex(VALUE obj, int depth, Out out, bool as_ok) {
    dump_obj_attrs(obj, rb_obj_class(obj), 0, depth, out);
}

static void dump_rational(VALUE obj, int depth, Out out, bool as_ok) {
    dump_obj_attrs(obj, rb_obj_class(obj), 0, depth, out);
}

static DumpFunc obj_funcs[] = {
    NULL,            // RUBY_T_NONE   = 0x00,
    dump_obj,        // RUBY_T_OBJECT = 0x01,
    dump_class,      // RUBY_T_CLASS  = 0x02,
    dump_class,      // RUBY_T_MODULE = 0x03,
    oj_dump_float,   // RUBY_T_FLOAT  = 0x04,
    dump_str,        // RUBY_T_STRING = 0x05,
    dump_regexp,     // RUBY_T_REGEXP = 0x06,
    dump_array,      // RUBY_T_ARRAY  = 0x07,
    dump_hash,       // RUBY_T_HASH   = 0x08,
    dump_struct,     // RUBY_T_STRUCT = 0x09,
    oj_dump_bignum,  // RUBY_T_BIGNUM = 0x0a,
    NULL,            // RUBY_T_FILE   = 0x0b,
    dump_data,       // RUBY_T_DATA   = 0x0c,
    NULL,            // RUBY_T_MATCH  = 0x0d,
    dump_complex,    // RUBY_T_COMPLEX  = 0x0e,
    dump_rational,   // RUBY_T_RATIONAL = 0x0f,
    NULL,            // 0x10
    oj_dump_nil,     // RUBY_T_NIL    = 0x11,
    oj_dump_true,    // RUBY_T_TRUE   = 0x12,
    oj_dump_false,   // RUBY_T_FALSE  = 0x13,
    dump_sym,        // RUBY_T_SYMBOL = 0x14,
    oj_dump_fixnum,  // RUBY_T_FIXNUM = 0x15,
};

void oj_dump_obj_val(VALUE obj, int depth, Out out) {
    int type = rb_type(obj);

    TRACE(out->opts->trace, "dump", obj, depth, TraceIn);
    if (MAX_DEPTH < depth) {
        rb_raise(rb_eNoMemError, "Too deeply nested.\n");
    }
    if (0 < type && type <= RUBY_T_FIXNUM) {
        DumpFunc f = obj_funcs[type];

        if (NULL != f) {
            f(obj, depth, out, false);
            TRACE(out->opts->trace, "dump", obj, depth, TraceOut);
            return;
        }
    }
    oj_dump_nil(Qnil, depth, out, false);
    TRACE(out->opts->trace, "dump", Qnil, depth, TraceOut);
}
