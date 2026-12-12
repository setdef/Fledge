/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * The Ruby of a macOS or Linux launcher that loads its runtime's shared
 * libruby when it starts, as the Windows launcher loads Ruby's DLL
 * (windows.c, load_ruby). The launcher links nothing of Ruby's: it
 * opens ROOT/lib/FLEDGE_LIBRUBY, the name the library gives itself
 * (Ruby's LIBRUBY_SONAME, which the runtime's build compiles in), and
 * takes the functions of ruby_api.h from it.
 *
 * Ruby is built with --enable-load-relative, so ruby_init_loadpath
 * derives its prefix from the file that holds libruby, ROOT/lib, whose
 * parent is ROOT whatever ROOT is named: unlike a launcher that libruby
 * is linked into (linked_ruby.c), this one runs from a folder named bin
 * or lib.
 *
 * RTLD_NOW finds a missing function of the library here, where the
 * launcher can still say so, rather than when Ruby first calls it.
 * RTLD_GLOBAL puts libruby's functions in the process's global scope,
 * where they are in a bin/ruby that links libruby, for an extension that
 * names no libruby. An extension that names libruby names it by the same
 * name, so the dynamic loader finds it among the libraries already
 * loaded, wherever the extension's run paths lead.
 */

#include "ruby_api.h"

#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <unistd.h>

#ifndef FLEDGE_LIBRUBY
#error "build with -DFLEDGE_LIBRUBY=\"libruby.so.4.1\", the name of Ruby's shared library in lib/ (its LIBRUBY_SONAME)"
#endif

/*
 * The address of a function libruby exports, as a pointer of the type
 * ruby_api.h gives it. POSIX has dlsym return a void * that a function
 * pointer can be converted from (XSH, dlsym), which C itself leaves
 * undefined, so the conversion is written out where -Wpedantic allows it.
 */
#define RUBY_FUNCTION(field, name)                                                                                     \
    do {                                                                                                               \
        void *address = dlsym(library, #name);                                                                         \
        if (address == NULL) {                                                                                         \
            snprintf(problem, size, "this app is damaged: its Ruby has no %s", #name);                                 \
            return -1;                                                                                                 \
        }                                                                                                              \
        __extension__(ruby->field = (__typeof__(ruby->field))address);                                                 \
    } while (0)

int
fledge_find_ruby(const char *root, struct fledge_ruby_api *ruby, char *problem, size_t size)
{
    char path[PATH_MAX];
    int length = snprintf(path, sizeof path, "%s/lib/%s", root, FLEDGE_LIBRUBY);

    if (length < 0 || (size_t)length >= sizeof path) {
        snprintf(problem, size, "the path to this app is too long");
        return -1;
    }

    void *library = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    if (library == NULL) {
        if (access(path, F_OK) != 0) {
            snprintf(problem, size, "this app is incomplete: %s is missing", path);
        } else {
            const char *why = dlerror();
            snprintf(problem, size, "could not load %s: %s", path, why != NULL ? why : "no reason given");
        }
        return -1;
    }

    RUBY_FUNCTION(sysinit, ruby_sysinit);
    RUBY_FUNCTION(init_stack, ruby_init_stack);
    RUBY_FUNCTION(init, ruby_init);
    RUBY_FUNCTION(options, ruby_options);
    RUBY_FUNCTION(executable_node, ruby_executable_node);
    RUBY_FUNCTION(eval_string_protect, rb_eval_string_protect);
    RUBY_FUNCTION(run_node, ruby_run_node);
    RUBY_FUNCTION(cleanup, ruby_cleanup);
    return 0;
}
