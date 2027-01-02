// Copyright (c) 2011 Peter Ohler. All rights reserved.
// Licensed under the MIT License. See LICENSE file in the project root for license details.

#ifndef OJ_DUMP_H
#define OJ_DUMP_H

#include <ruby.h>

#include "oj.h"
#include "simd.h"

#define MAX_DEPTH 1000

// Extra padding at end of buffer.
#define BUFFER_EXTRA 64

#ifdef HAVE_SIMD_NEON
extern void initialize_neon(void);
#endif /* HAVE_SIMD_NEON */

extern void oj_dump_nil(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_true(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_false(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_fixnum(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_bignum(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_float(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_str(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_sym(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_class(VALUE obj, int depth, Out out, bool as_ok);

extern void oj_dump_raw(const char *str, size_t cnt, Out out);
extern void oj_dump_cstr(const char *str, size_t cnt, bool is_sym, bool escape1, Out out);
extern void oj_dump_ruby_time(VALUE obj, Out out);
extern void oj_dump_xml_time(VALUE obj, Out out);
extern void oj_dump_time(VALUE obj, Out out, int withZone);
extern void oj_dump_obj_to_s(VALUE obj, Out out);

extern const char *oj_nan_str(VALUE obj, int opt, int mode, bool plus, bool nan, size_t *lenp);

// initialize an out buffer with the provided stack allocated memory
extern void oj_out_init(Out out);
// clean up the out buffer if it uses heap allocated memory
extern void oj_out_free(Out out);

extern void oj_grow_out(Out out, size_t len);
extern long oj_check_circular(VALUE obj, Out out);

extern void oj_dump_strict_val(VALUE obj, int depth, Out out);
extern void oj_dump_null_val(VALUE obj, int depth, Out out);
extern void oj_dump_obj_val(VALUE obj, int depth, Out out);
extern void oj_dump_compat_val(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_rails_val(VALUE obj, int depth, Out out);
extern void oj_dump_custom_val(VALUE obj, int depth, Out out, bool as_ok);
extern void oj_dump_wab_val(VALUE obj, int depth, Out out);

extern void oj_dump_raw_json(VALUE obj, int depth, Out out);

extern VALUE oj_add_to_json(int argc, VALUE *argv, VALUE self);
extern VALUE oj_remove_to_json(int argc, VALUE *argv, VALUE self);

extern size_t oj_dump_float_printf(char *buf, size_t blen, VALUE obj, double d, const char *format);
extern size_t oj_dump_float_round_trip(char *buf, size_t blen, VALUE obj, double d);

extern time_t oj_sec_from_time_hard_way(VALUE obj);

extern bool oj_key_skip(VALUE key, const char *only, const char *except);

// Convert a String to UTF-8 so the dump writes the text it encodes instead of
// its bytes. The String itself is returned when no conversion is needed. A
// binary String is left alone: it cannot be converted anyway and
// rb_str_conv_enc() allocates on every attempt. The caller has to keep the
// result reachable until it is done with the bytes.
inline static VALUE oj_str_to_utf8(VALUE obj) {
    int idx = RB_ENCODING_GET(obj);

    if (oj_utf8_encoding_index != idx && oj_usascii_encoding_index != idx && oj_ascii8bit_encoding_index != idx &&
        !rb_enc_str_asciionly_p(obj)) {
        rb_encoding *enc = rb_enc_from_index(idx);

        obj = rb_str_conv_enc(obj, enc, oj_utf8_encoding);
    }
    return obj;
}

// Returns the name of a class. The caller has to keep the String with
// RB_GC_GUARD() for as long as it uses the bytes. Nothing holds the name of an
// anonymous class, and a compaction can move the name of any other class.
inline static VALUE oj_class_name(VALUE clas) {
#ifndef TRUFFLERUBY
    // rb_class_name() copies the name of a named class, rb_mod_name() does not.
    VALUE name = rb_mod_name(clas);

    if (Qnil != name) {
        return name;
    }
#endif
    return rb_class_name(clas);
}

// True if d is a whole number that fits in a long long and so can be written
// in full with "%.1f". A double outside that range can not be cast to a long
// long, so the range is checked first.
inline static bool oj_float_is_whole(double d) {
    return -9223372036854775808.0 <= d && d < 9223372036854775808.0 && d == (double)(long long int)d;
}

inline static void assure_size(Out out, size_t len) {
    if (out->end - out->cur <= (long)len) {
        oj_grow_out(out, len);
    }
}

// Bytes that fill_indent(), or the dump_opts equivalent used when :indent is a
// String, writes at this depth. nl_size is array_size or hash_size.
inline static size_t indent_len(Out out, int depth, size_t nl_size) {
    if (out->opts->dump_opts.use) {
        return depth * out->opts->dump_opts.indent_size + nl_size;
    }
    return depth * out->indent + 1;
}

inline static int out_indent(Options copts) {
    return 0 > copts->indent ? 0 : copts->indent;
}

inline static void fill_indent(Out out, int cnt) {
    if (0 < out->indent) {
        cnt *= out->indent;
        assure_size(out, cnt + 1);
        *out->cur++ = '\n';
        memset(out->cur, ' ', cnt);
        out->cur += cnt;
    }
}

inline static bool dump_ignore(Options opts, VALUE obj) {
    if (NULL != opts->ignore && (ObjectMode == opts->mode || CustomMode == opts->mode)) {
        VALUE *vp   = opts->ignore;
        VALUE  clas = rb_obj_class(obj);

        for (; Qnil != *vp; vp++) {
            if (clas == *vp) {
                return true;
            }
        }
    }
    return false;
}

inline static void dump_ulong(unsigned long num, Out out) {
    char   buf[32];
    char  *b   = buf + sizeof(buf) - 1;
    size_t cnt = 0;

    *b-- = '\0';
    if (0 < num) {
        b = oj_longlong_to_string((long long)num, false, b);
    } else {
        *b = '0';
    }
    cnt = sizeof(buf) - (b - buf) - 1;
    APPEND_CHARS(out->cur, b, cnt);
    *out->cur = '\0';
}

#endif /* OJ_DUMP_H */
