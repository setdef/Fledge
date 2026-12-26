/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * Fledge's launcher for macOS and Linux: the program a person runs.
 *
 * A built app is a folder. The launcher sits at its top, renamed to the
 * app's name, beside the Ruby it embeds and the app it runs:
 *
 *   NAME                       this program
 *   fledge.cfg                 what it runs (config.c)
 *   bin/ruby                   Ruby's own program, for RbConfig.ruby,
 *                              which runs this program again when it
 *                              is given ENTRY (relaunch.c)
 *   lib/ruby/4.1.0+5/          Ruby's standard library
 *   lib/ruby/gems/4.1.0+5/     Ruby's default and bundled gems, and the
 *                              app's own
 *   lib/libruby.so.N           Ruby's shared library, which loaded_ruby.c loads
 *   libexec/cert.pem           certificate authorities for HTTPS
 *   notices/                   the licenses of everything above
 *   app/                       the app's project, such as app/main.rb, or
 *                              app/exe/my_cool_app beside its Gemfile
 *
 * Ruby runs in this program's process. The program calls Ruby through
 * the pointers of ruby_api.h, which loaded_ruby.c points at the
 * runtime's shared libruby, lib/libruby.so.N or lib/libruby.N.dylib,
 * which it loads. It starts Ruby the way
 * Ruby's own main.c does (main.c lines 37 to 63 at Ruby
 * 4.1.0-preview1): setlocale, ruby_sysinit, then, since ruby_start_main
 * is a plain call off WebAssembly (ruby/ruby.h), RUBY_INIT_STACK,
 * ruby_init, and ruby_run_node(ruby_options(...)). Ruby runs on the
 * process's main thread, where macOS wants windows and events. Beyond
 * that it does five things Ruby's main.c does not:
 *
 *   1. It finds the folder it lives in (fledge_executable_path, one file
 *      per operating system), and reads fledge.cfg there, which names the
 *      program in app/ to run, ENTRY, and the app's Gemfile, if it has one.
 *      In an app of several programs, each a copy of this launcher, it
 *      reads the section of fledge.cfg named as its own file is.
 *      On Linux, it then has the loader look for each library the app's
 *      gems load from the distribution, which fledge.cfg lists, and
 *      names the first one this computer lacks instead of starting Ruby
 *      (find_system_libraries, linux.c), and then has libgirepository
 *      load each typelib they load, which fledge.cfg also lists
 *      (find_system_typelibs). On macOS, it instead refuses a computer
 *      older than the macOS that fledge.cfg gives for the app
 *      (check_macos_version).
 *   2. It sets aside every environment variable through which a Ruby
 *      that happens to be installed on the computer could change how
 *      Ruby boots: RUBYOPT, RUBYLIB, GEM_HOME, BUNDLE_GEMFILE, and the
 *      rest (see scrub.c, which windows.c shares). The runtime's own
 *      lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb then keeps
 *      RubyGems to the runtime's gems, away from ~/.gem.
 *   3. It runs the app with arguments equivalent to
 *        NAME --disable=rubyopt -- ROOT/app/ENTRY ARGS
 *      which is what ruby ROOT/app/ENTRY ARGS does with no RUBYOPT: no -I, so
 * the app loads its own files with      require_relative, and no --yjit, so
 * RubyVM::YJIT.enabled? is      false until the app enables it, as under ruby.
 * ROOT/app is named      by its real path, which in a macOS .app is
 * Contents/Resources/app      (find_app_folder). On macOS, when Launch Services
 * started the      app's bundle with documents, their paths follow ARGS, since
 * they      came in an Apple event rather than in argv
 *      (find_launch_documents, documents.c).
 *   4. Once Ruby has booted and before ENTRY runs, it fixes RubyGems'
 *      paths, and for an app with a Gemfile has Bundler set up the app's
 *      gems, as bundle exec would (setup_bundler).
 *   5. Then it puts the variables of step 2 back, so ENV and the app's
 *      child processes see what they would see without Fledge: as they
 *      were (restore_environment), or for an app with a Gemfile beneath
 *      Bundler's own settings, as bundle exec composes them
 *      (bundle_environment, bundler.c). PATH stays the person's, with
 *      the bin folder of the app's Ruby put before it in step 4, before
 *      Bundler loads, as a developer's shell has the Ruby they run
 *      (put_ruby_on_path).
 *
 * It exits with the app's exit status, or, when it cannot start the app,
 * with a status from sysexits(3) (launcher.h).
 */

#include "launcher.h"
#include "ruby_api.h"

#include <errno.h>
#include <limits.h>
#include <locale.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* As in Ruby's main.c (line 35 at v4.1.0-preview1): lets the VM declare
 * any globals it needs. */
RUBY_GLOBAL_SETUP

extern char **environ;

/* The launcher's file name, for messages. Set once in main. */
static const char *program_name = "launcher";

/* The functions of the app's Ruby. Set once in main. */
static struct fledge_ruby_api ruby_api;

/*
 * Prints "NAME: message" to standard error and exits with status, as
 * Ruby's own "ruby: message" does. A person who runs an app never asked
 * for Ruby, so messages name the app, not Ruby.
 */
static void fail_with(int status, const char *format, ...) __attribute__((format(printf, 2, 3), noreturn));

static void
fail_with(int status, const char *format, ...)
{
    va_list arguments;

    fprintf(stderr, "%s: ", program_name);
    va_start(arguments, format);
    vfprintf(stderr, format, arguments);
    va_end(arguments);
    fputc('\n', stderr);
    exit(status);
}

#define fail(...) fail_with(FLEDGE_EXIT_SOFTWARE, __VA_ARGS__)

/*
 * The variables scrub_environment set aside, as "NAME=value" copies, for
 * restore_environment to put back.
 */
static char **set_aside;
static size_t set_aside_count;

/*
 * Removes every variable scrub.c names (RUBYOPT, RUBYLIB, GEM_HOME,
 * BUNDLE_GEMFILE, and the rest), keeping a copy of each. unsetenv
 * rearranges environ, so the scan starts over after each removal;
 * environments are small.
 *
 * An entry without "=" is no variable: execve(2) passes any string, but
 * getenv and unsetenv look only for "NAME=", and Ruby's ENV skips such
 * an entry (hash.c, env_each_pair, at Ruby 4.1.0-preview1), so nothing
 * in Ruby reads it. unsetenv cannot remove it either, and the scan would
 * find it again for ever, so it stays, as it would under ruby.
 */
static void
scrub_environment(void)
{
    int removed;

    do {
        removed = 0;
        for (char **entry = environ; entry != NULL && *entry != NULL; entry++) {
            const char *equals = strchr(*entry, '=');
            if (equals == NULL || !fledge_is_scrubbed(*entry, 0)) continue;

            char **grown = realloc(set_aside, (set_aside_count + 1) * sizeof *set_aside);
            if (grown == NULL) fail("out of memory");
            set_aside = grown;
            set_aside[set_aside_count] = strdup(*entry);
            if (set_aside[set_aside_count] == NULL) fail("out of memory");
            set_aside_count++;

            char *name = strndup(*entry, (size_t)(equals - *entry));
            if (name == NULL) fail("out of memory");
            int status = unsetenv(name);
            free(name);
            if (status != 0) fail("could not clear the environment: %s", strerror(errno));
            removed = 1;
            break;
        }
    } while (removed);
}

/*
 * Forgets the variables scrub_environment set aside, once they are back.
 */
static void
forget_set_aside(void)
{
    for (size_t index = 0; index < set_aside_count; index++) free(set_aside[index]);
    free(set_aside);
    set_aside = NULL;
    set_aside_count = 0;
}

/*
 * Puts back every variable scrub_environment set aside, with its
 * original value, for an app without a Gemfile, whose boot sets none of
 * them. Ruby's ENV reads the process's environment on every access
 * (hash.c, env_fetch and getenv), so the app's ENV, and every process it
 * starts, see them. Ruby's own gem_prelude.rb does the same with
 * BUNDLER_SETUP: it removes the variable while RubyGems loads and puts
 * it back afterwards.
 */
static void
restore_environment(void)
{
    for (size_t index = 0; index < set_aside_count; index++) {
        char *entry = set_aside[index];
        char *equals = strchr(entry, '=');

        if (equals != NULL) {
            *equals = '\0';
            if (getenv(entry) == NULL && setenv(entry, equals + 1, 1) != 0) {
                fail("could not restore %s: %s", entry, strerror(errno));
            }
            *equals = '=';
        }
    }
    forget_set_aside();
}

/*
 * Puts back every variable scrub_environment set aside for an app with a
 * Gemfile, once Bundler has set up its gems, beneath Bundler's own
 * settings, as bundle exec would have composed them over the person's
 * environment, and records the person's environment as the one Bundler
 * started from (bundler.c).
 */
static void
bundle_environment(void)
{
    size_t length = 0;

    for (size_t index = 0; index < set_aside_count; index++) length += strlen(set_aside[index]) + 1;

    char *variables = malloc(length + 1);
    if (variables == NULL) fail("out of memory");
    char *next = variables;
    for (size_t index = 0; index < set_aside_count; index++) {
        size_t size = strlen(set_aside[index]) + 1;
        memcpy(next, set_aside[index], size);
        next += size;
    }

    char *code = fledge_bundle_environment_code(variables, length);
    free(variables);
    if (code == NULL) fail("out of memory");

    int state = 0;
    ruby_api.eval_string_protect(code, &state);
    free(code);
    if (state != 0) fail("could not set up this app's environment");
    forget_set_aside();
}

/*
 * Puts the bin folder of the app's Ruby first on PATH, as a developer's
 * shell has it for ruby main.rb or bundle exec, so the app's
 * system("rake") and system("ruby") find the app's own (bundler.c,
 * fledge_ruby_on_path_code). It runs before Bundler loads, so the PATH
 * Bundler records as the one it started from has it too.
 */
static void
put_ruby_on_path(void)
{
    int state = 0;

    ruby_api.eval_string_protect(fledge_ruby_on_path_code, &state);
    if (state != 0) fail("could not set up this app's environment");
}

/*
 * Has RubyGems work out its gem paths now, from the environment Ruby
 * booted with, before restore_environment puts GEM_HOME and GEM_PATH
 * back. Gem.paths reads them once and keeps the answer (rubygems.rb,
 * Gem.paths, at Ruby 4.1.0-preview1), so the app's gems stay the
 * runtime's even when the person has GEM_HOME set; a child Ruby the app
 * starts still reads the person's own.
 */
static void
pin_rubygems(void)
{
    int state = 0;

    ruby_api.eval_string_protect("Gem.paths if defined?(Gem.paths)", &state);
    if (state != 0) fail("could not start RubyGems");
}

/* The folder this program lives in, what its fledge.cfg says, and the
 * app folder beside it, ROOT/app, as it really is (find_app_folder). */
static char root[PATH_MAX];
static struct fledge_config app_config;
static char app_folder[PATH_MAX];

/*
 * Has Bundler set up the gems of the app's Gemfile, which fledge build
 * installed into the runtime's gem folder, as bundle exec would before
 * running ENTRY. The person's own Bundler settings are still
 * set aside: BUNDLE_GEMFILE names the app's Gemfile, and
 * BUNDLE_USER_CONFIG names the app's own .bundle/config, which fledge
 * build wrote, in place of ~/.bundle/config, so nothing of the person's
 * changes which gems load; Bundler gets its settings through the
 * environment, and reads no settings file (bundler.c). The Bundler is the one fledge.cfg names, or
 * the runtime's own (bundler.c). It is required first, so the environment
 * it records as the one it started from (Bundler.original_env) is the one
 * Ruby booted with, without the launcher's two variables, which
 * bundle_environment then completes with the person's own. It returns
 * 0, or Ruby's state for the error Bundler raised, which run_ruby hands
 * to ruby_cleanup: Ruby then reports it, and ends the program with the
 * status it gives any error left unrescued, as bundle exec's
 * -rbundler/setup does (bundler.c).
 */
static int
setup_bundler(void)
{
    static char gemfile[PATH_MAX];
    static char settings[PATH_MAX];
    static char require_bundler[FLEDGE_BUNDLER_CODE_MAX];
    static char bundler_setup[FLEDGE_BUNDLER_CODE_MAX];
    int gemfile_length = snprintf(gemfile, sizeof gemfile, "%s/%s", app_folder, app_config.gemfile);
    int settings_length = snprintf(settings, sizeof settings, "%s/.bundle/config", app_folder);
    int state = 0;

    if (gemfile_length < 0 || (size_t)gemfile_length >= sizeof gemfile || settings_length < 0 ||
        (size_t)settings_length >= sizeof settings) {
        fail("the path to this app is too long");
    }
    if (fledge_bundler_code(require_bundler, sizeof require_bundler, app_config.bundler, 0) != 0 ||
        fledge_bundler_code(bundler_setup, sizeof bundler_setup, app_config.bundler, 1) != 0) {
        fail("this app is damaged: its Bundler's version is too long");
    }
    ruby_api.eval_string_protect(require_bundler, &state);
    if (state != 0) fail("could not start Bundler");
    if (setenv("BUNDLE_GEMFILE", gemfile, 1) != 0 || setenv("BUNDLE_USER_CONFIG", settings, 1) != 0) {
        fail("could not set up Bundler: %s", strerror(errno));
    }
    ruby_api.eval_string_protect(bundler_setup, &state);
    if (state != 0) return state;
    if (unsetenv("BUNDLE_USER_CONFIG") != 0) fail("could not clear the environment: %s", strerror(errno));
    return 0;
}

/* The folder the launcher sits in. */
static void
find_root(size_t size)
{
    if (fledge_executable_path(root, size) != 0) {
        fail("could not find where this app is: %s", strerror(errno));
    }

    char *slash = strrchr(root, '/');
    if (slash == NULL) fail("could not find where this app is: %s", root);
    program_name = slash + 1;
    *slash = '\0';
}

/* The folder of the app whose Ruby runs: the launcher's, or for a program
 * that runs on the Ruby of the app it is in, that app's
 * (find_ruby_root). */
static char ruby_root[PATH_MAX];

/*
 * Finds the app whose Ruby runs. A program whose fledge.cfg names the
 * outer Ruby has it two folders up, but only while it is where fledge
 * build put it: a copy of its folder made elsewhere would find another
 * Ruby there, or anything named as one. So its folder must be
 * FLEDGE_TOOL_FOLDER of a folder that has an app's fledge.cfg, or the
 * launcher stops before it loads anything.
 */
static void
find_ruby_root(void)
{
    static char config[PATH_MAX];
    static const char tool[] = "/" FLEDGE_TOOL_FOLDER;

    strcpy(ruby_root, root);
    if (app_config.ruby == NULL) return;

    size_t length = strlen(root);
    size_t tool_length = sizeof tool - 1;
    if (length <= tool_length || strcmp(root + length - tool_length, tool) != 0) {
        fail_with(FLEDGE_EXIT_NO_APP,
                  "this program runs on the Ruby of the app it came in, and %s is not that app's " FLEDGE_TOOL_FOLDER,
                  root);
    }
    ruby_root[length - tool_length] = '\0';
    int config_length = snprintf(config, sizeof config, "%s/%s", ruby_root, FLEDGE_CONFIG);
    if (config_length < 0 || (size_t)config_length >= sizeof config) fail("the path to this app is too long");
    if (access(config, R_OK) != 0) {
        fail_with(FLEDGE_EXIT_NO_APP, "this program runs on the Ruby of the app it came in, and %s is missing", config);
    }
}

/* Fills ruby_api in, or says why the app's Ruby cannot start
 * (ruby_api.h). */
static void
find_ruby(void)
{
    static char problem[PATH_MAX + 512];

    if (fledge_find_ruby(ruby_root, &ruby_api, problem, sizeof problem) != 0) fail("%s", problem);
}

/*
 * Reads ROOT/fledge.cfg into app_config (config.c). A missing file is a
 * missing input, as a missing ENTRY is (EX_NOINPUT); one that cannot be
 * read or says something wrong is a damaged app.
 */
static void
read_config(void)
{
    static char path[PATH_MAX];
    static char text[65536];
    int length = snprintf(path, sizeof path, "%s/%s", root, FLEDGE_CONFIG);
    const char *problem = "is unreadable";

    if (length < 0 || (size_t)length >= sizeof path) fail("the path to this app is too long");

    FILE *file = fopen(path, "rb");
    if (file == NULL) {
        if (errno == ENOENT) fail_with(FLEDGE_EXIT_NO_APP, "this app is incomplete: %s is missing", path);
        fail("could not read %s: %s", path, strerror(errno));
    }
    size_t size = fread(text, 1, sizeof text - 1, file);
    int unreadable = ferror(file);
    fclose(file);
    if (unreadable) fail("could not read %s", path);
    if (size == sizeof text - 1 || memchr(text, '\0', size) != NULL)
        fail("this app is damaged: %s is not a fledge.cfg", path);
    text[size] = '\0';
    int parsed = fledge_parse_config(text, program_name, fledge_same_ascii_name, &app_config, &problem);
    if (parsed == FLEDGE_CONFIG_NO_PROGRAM) {
        fail_with(FLEDGE_EXIT_NO_APP, "this app is incomplete: %s has no program named %s", path, program_name);
    }
    if (parsed != 0) fail("this app is damaged: %s %s", path, problem);
}

#ifdef __linux__
/*
 * On Linux, refuses to start an app whose gems load a library from the
 * distribution (fledge.cfg's system_libraries) that this
 * computer's loader cannot load, naming the library, with EX_OSFILE: a
 * gem's extension would otherwise fail when Ruby required it, with a
 * LoadError that names the gem (linux.c).
 */
static void
find_system_libraries(void)
{
    static char library[512];
    static char reason[512];

    if (app_config.system_libraries == NULL) return;
    if (fledge_find_system_libraries(app_config.system_libraries, library, reason, sizeof library) == 0) return;
    fail_with(FLEDGE_EXIT_OSFILE,
              "this app needs %s, which this computer does not have (%s). Install it from your Linux distribution's "
              "packages, then run the app again",
              library, reason);
}

/*
 * On Linux, refuses to start an app whose gems load a typelib from the
 * distribution (fledge.cfg's system_typelibs) that this computer's
 * libgirepository cannot load, naming it, with EX_OSFILE, as
 * find_system_libraries does for a library: the gem would otherwise
 * raise Ruby's GObjectIntrospection::RepositoryError (linux.c). When
 * libgirepository itself will not load, it names that library instead.
 */
static void
find_system_typelibs(void)
{
    static char typelib[512];
    static char reason[512];

    if (app_config.system_typelibs == NULL) return;
    int found = fledge_find_system_typelibs(app_config.system_typelibs, typelib, reason, sizeof typelib);
    if (found == 0) return;
    fail_with(FLEDGE_EXIT_OSFILE,
              "this app needs %s%s, which this computer does not have (%s). Install it from your Linux distribution's "
              "packages, then run the app again",
              typelib, found == -1 ? ".typelib" : "", reason);
}
#endif

#ifdef __APPLE__
/*
 * On macOS, refuses to start an app on a Mac older than the app's
 * (fledge.cfg's macos_minimum), with EX_OSFILE. Launch Services already
 * refuses to open such a windowed app, by its Info.plist; nothing else
 * would tell the person who runs a console program, or runs a bundle's
 * program from a terminal.
 */
static void
check_macos_version(void)
{
    char found[64];

    if (app_config.macos_minimum == NULL) return;
    if (fledge_macos_version(found, sizeof found) != 0) fail("could not read this Mac's version: %s", strerror(errno));
    if (!fledge_older_version(found, app_config.macos_minimum)) return;
    fail_with(FLEDGE_EXIT_OSFILE,
              "this app needs macOS %s or newer, and this computer has macOS %s. Update macOS, then run the app again",
              app_config.macos_minimum, found);
}
#endif

/*
 * Finds the app folder beside the launcher, ROOT/app, by its real path.
 * In a macOS .app, ROOT is Contents/MacOS and its app is a link to
 * Contents/Resources/app (Fledge::MacBundle), where Ruby's prefix is
 * too. Ruby resolves links for __dir__ but not for $0 or __FILE__, so
 * an entry run through the link would put File.dirname(__FILE__) in
 * one folder and __dir__ in another. Everywhere
 * else ROOT is already a real path and app a real folder, so this
 * changes nothing. A missing app folder stays ROOT/app, for
 * build_ruby_arguments to name.
 */
static void
find_app_folder(void)
{
    char linked[PATH_MAX];
    int length = snprintf(linked, sizeof linked, "%s/app", root);

    if (length < 0 || (size_t)length >= sizeof linked) fail("the path to this app is too long");
    if (realpath(linked, app_folder) == NULL) strcpy(app_folder, linked);
}

/* Ruby's argument vector, built in main and handed to ruby_options. */
static char **ruby_argv;
static int ruby_argc;

/*
 * As rb_main in Ruby's main.c, with the launcher's arguments: the
 * address of a variable in this frame tells Ruby where the stack it
 * scans for references begins (RUBY_INIT_STACK), so this frame must be
 * a real one, below main's.
 *
 * SPDX-SnippetBegin
 * SPDX-License-Identifier: Ruby OR BSD-2-Clause
 * SPDX-SnippetCopyrightText: 1993-2007 Yukihiro Matsumoto
 * SPDX-SnippetComment: rb_main, adapted from Ruby's main.c (lines 37 to
 *   43) at Ruby v4.1.0-preview1 (2d08b5f42f), as Lota's launcher spike
 *   first did (setdef/lota, ADR 002), with RUBY_INIT_STACK spelled out
 *   through a function pointer, and pin_rubygems, put_ruby_on_path,
 *   setup_bundler, bundle_environment, and restore_environment between
 *   ruby_options and ruby_run_node.
 */
static int __attribute__((noinline))
run_ruby(int argc, char **argv)
{
    VALUE variable_in_this_stack_frame = 0;

    ruby_api.init_stack(&variable_in_this_stack_frame);
    ruby_api.init();
    void *node = ruby_api.options(argc, argv);
    if (ruby_api.executable_node(node, NULL)) {
        pin_rubygems();
        put_ruby_on_path();
        if (app_config.gemfile != NULL) {
            int state = setup_bundler();
            if (state != 0) return ruby_api.cleanup(state);
            pin_rubygems();
            bundle_environment();
        }
    }
    restore_environment();
    return ruby_api.run_node(node);
}
/* SPDX-SnippetEnd */

/*
 * The paths of the documents Launch Services opened a macOS app with,
 * which follow the arguments it was given (find_launch_documents).
 */
static char **documents;
static int document_count;

/*
 * On macOS, takes the documents of the launch's Open Documents Apple
 * event, which Finder's double-click on a document sends in place of an
 * argument, so the program gets them in ARGV as ruby main.rb FILE gives
 * it, and as Windows and Linux give it (documents.c).
 */
static void
find_launch_documents(void)
{
#ifdef __APPLE__
    document_count = fledge_launch_documents(&documents);
#endif
}

/*
 * Builds the arguments Ruby sees: the given ones, then the documents.
 */
static void
build_ruby_arguments(int argc, char **argv)
{
    static char entry[PATH_MAX];
    int entry_length = snprintf(entry, sizeof entry, "%s/%s", app_folder, app_config.entry);

    if (entry_length < 0 || (size_t)entry_length >= sizeof entry) fail("the path to this app is too long");

    struct stat status;
    if (stat(entry, &status) != 0 || !S_ISREG(status.st_mode)) {
        fail_with(FLEDGE_EXIT_NO_APP, "this app is incomplete: %s is missing", entry);
    }

    static char disable_rubyopt[] = "--disable=rubyopt";
    static char end_of_options[] = "--";
    char *before_app_arguments[] = {argv[0], disable_rubyopt, end_of_options, entry};
    size_t fixed = sizeof before_app_arguments / sizeof before_app_arguments[0];
    size_t given = (size_t)(argc > 1 ? argc - 1 : 0);
    size_t count = fixed + given + (size_t)document_count;

    ruby_argv = calloc(count + 1, sizeof *ruby_argv);
    if (ruby_argv == NULL) fail("out of memory");
    memcpy(ruby_argv, before_app_arguments, sizeof before_app_arguments);
    for (int index = 1; index < argc; index++) ruby_argv[fixed + (size_t)index - 1] = argv[index];
    for (int index = 0; index < document_count; index++) ruby_argv[fixed + given + (size_t)index] = documents[index];
    ruby_argc = (int)count;
}

/*
 * SPDX-SnippetBegin
 * SPDX-License-Identifier: Ruby OR BSD-2-Clause
 * SPDX-SnippetCopyrightText: 1993-2007 Yukihiro Matsumoto
 * SPDX-SnippetComment: main, adapted from Ruby's main.c (lines 51 to 63)
 *   at Ruby v4.1.0-preview1 (2d08b5f42f), with the launcher's own steps
 *   before ruby_sysinit.
 */
int
main(int argc, char **argv)
{
    find_root(sizeof root);
    read_config();
    find_ruby_root();
#ifdef __linux__
    find_system_libraries();
    find_system_typelibs();
#endif
#ifdef __APPLE__
    check_macos_version();
#endif
    find_app_folder();
    find_launch_documents();
    scrub_environment();
    setlocale(LC_CTYPE, "");
    find_ruby();

    ruby_api.sysinit(&argc, &argv);
    build_ruby_arguments(argc, argv);
    return run_ruby(ruby_argc, ruby_argv);
}
/* SPDX-SnippetEnd */
