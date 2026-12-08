/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT-0
 */

#include <errno.h>
#include <iconv.h>
#include <ruby.h>

/* Transcode.to_latin1(text): +text+, UTF-8, as ISO-8859-1 bytes, from iconv. */
static VALUE
transcode_to_latin1(VALUE self, VALUE text)
{
    StringValue(text);
    iconv_t converter = iconv_open("ISO-8859-1", "UTF-8");
    if (converter == (iconv_t)-1) {
        rb_sys_fail("iconv_open");
    }
    char *in = RSTRING_PTR(text);
    size_t in_left = (size_t)RSTRING_LEN(text);
    VALUE out = rb_str_buf_new((long)in_left);
    char *start = RSTRING_PTR(out);
    char *cursor = start;
    size_t out_left = in_left;
    size_t converted = iconv(converter, &in, &in_left, &cursor, &out_left);
    int saved = errno;
    iconv_close(converter);
    if (converted == (size_t)-1) {
        errno = saved;
        rb_sys_fail("iconv");
    }
    rb_str_set_len(out, cursor - start);
    return out;
}

void
Init_transcode(void)
{
    VALUE transcode = rb_define_module("Transcode");
    rb_define_module_function(transcode, "to_latin1", transcode_to_latin1, 1);
}
