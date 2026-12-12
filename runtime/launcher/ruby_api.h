/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * The functions of Ruby's that a launcher calls, each through a pointer,
 * so that the same launcher starts a Ruby that is linked into it and one
 * it loads when it starts. windows.c fills the pointers in from Ruby's
 * DLL. On macOS and Linux, linked_ruby.c fills them in from the libruby
 * linked into the launcher, and loaded_ruby.c from the runtime's shared
 * libruby, which it loads.
 *
 * Only a file that calls Ruby includes this one, and it includes
 * Ruby's headers through it.
 */

#ifndef FLEDGE_RUBY_API_H
#define FLEDGE_RUBY_API_H

#include <stddef.h>

/*
 * Ruby's headers declare the functions the launcher calls through
 * pointers, so the pointers' types are Ruby's own. A launcher may link
 * nothing of Ruby, so ruby/subst.h's renames (snprintf to ruby_snprintf
 * and the like) must not apply.
 */
#define RUBY_DONT_SUBST
#include <ruby.h>

/*
 * ruby/ruby.h also defines errno as a call of Ruby's rb_errno_ptr, so
 * that an extension reads the errno of the thread Ruby runs it on. The
 * launcher reads errno right after its own call of the C library, with
 * no call of Ruby's between, and must link nothing of Ruby, so its errno
 * is the C library's, which ruby.h keeps behind rb_orig_errno_ptr.
 */
#undef errno
#define errno (*rb_orig_errno_ptr())

/*
 * The functions Ruby's main.c calls, and the three the launcher calls
 * between ruby_options and ruby_run_node, or in their place, typed by
 * Ruby's own headers. main.c's ruby_start_main is none of them: off
 * WebAssembly it is a macro that calls its argument (ruby/ruby.h).
 */
struct fledge_ruby_api {
    __typeof__(ruby_sysinit) *sysinit;
    __typeof__(ruby_init_stack) *init_stack;
    __typeof__(ruby_init) *init;
    __typeof__(ruby_options) *options;
    __typeof__(ruby_executable_node) *executable_node;
    __typeof__(rb_eval_string_protect) *eval_string_protect;
    __typeof__(ruby_run_node) *run_node;
    __typeof__(ruby_cleanup) *cleanup;
};

#ifndef _WIN32
/*
 * Fills ruby in with the functions of the app's Ruby, for the launcher in
 * the folder root. Returns 0, or -1 with problem, which holds size bytes,
 * set to why this app's Ruby cannot start, as words that follow
 * "NAME: ".
 */
int fledge_find_ruby(const char *root, struct fledge_ruby_api *ruby, char *problem, size_t size);
#endif

#endif
