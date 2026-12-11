/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * The Ruby of a macOS or Linux launcher that a static libruby is linked
 * into, which makes the launcher the Ruby interpreter.
 *
 * A gem's extension takes Ruby's functions from the launcher, which
 * exports them. Ruby is built with --enable-load-relative, so
 * ruby_init_loadpath derives its prefix when it runs from the file that
 * holds libruby (ruby.c lines 593 to 743 at Ruby 4.1.0-preview1), which
 * is the launcher: the prefix is the folder the launcher is in, and Ruby
 * looks for ROOT/lib/ruby/4.1.0+5, as its own bin/ruby does. When that
 * folder is named bin (in any case) or lib, ruby.c takes its parent as
 * the prefix instead, so the launcher refuses to run from such a folder
 * rather than run with a standard library from somewhere else.
 *
 * On glibc Linux, libruby calls crypt(3) from libxcrypt, which is LGPL.
 * The launcher links it dynamically, from ROOT/lib, through an RPATH of
 * $ORIGIN/lib set when it is built, so that whoever receives an app can
 * replace that library. A DT_RPATH, unlike a DT_RUNPATH, is searched
 * before LD_LIBRARY_PATH, so the computer's libraries cannot stand in
 * for it either.
 */

#include "ruby_api.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

int
fledge_find_ruby(const char *root, struct fledge_ruby_api *ruby, char *problem, size_t size)
{
    const char *slash = strrchr(root, '/');
    const char *folder = slash != NULL ? slash + 1 : root;

    /*
     * SPDX-SnippetBegin
     * SPDX-License-Identifier: Ruby OR BSD-2-Clause
     * SPDX-SnippetCopyrightText: 1993-2007 Yukihiro Matsumoto
     * SPDX-SnippetComment: The test of ruby_init_loadpath in ruby.c
     *   (lines 712 to 722) at Ruby v4.1.0-preview1 (2d08b5f42f): "/bin"
     *   matched in any case, "/lib" exactly.
     */
    if (strcasecmp(folder, "bin") == 0 || strcmp(folder, "lib") == 0) {
        snprintf(problem, size,
                 "this app cannot run from a folder named \"%s\"; rename the folder or move the app out of it", folder);
        return -1;
    }
    /* SPDX-SnippetEnd */

    ruby->sysinit = ruby_sysinit;
    ruby->init_stack = ruby_init_stack;
    ruby->init = ruby_init;
    ruby->options = ruby_options;
    ruby->executable_node = ruby_executable_node;
    ruby->eval_string_protect = rb_eval_string_protect;
    ruby->run_node = ruby_run_node;
    ruby->cleanup = ruby_cleanup;
    return 0;
}
