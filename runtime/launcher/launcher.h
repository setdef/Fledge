/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * What the launcher's files share.
 *
 * The launcher is one program per platform family. unix.c holds what
 * macOS and Linux share: the start of the app, and the hand-off to its
 * Ruby, whose functions it has through ruby_api.h, from loaded_ruby.c.
 * One file for each answers the one question POSIX cannot, "where is the
 * file I am running from?": darwin.c with _NSGetExecutablePath, linux.c
 * with /proc/self/exe. windows.c is
 * the whole launcher on Windows, where everything else differs too: a
 * wide-character entry point, Ruby in a DLL loaded at run time, and an
 * environment kept in two copies. scrub.c holds one rule every
 * operating system shares: which variables a person's own Ruby may not
 * pass to an app. config.c holds another: how to read fledge.cfg, which
 * says what the app runs. bundler.c holds a third: how an app with a
 * Gemfile gets the Bundler and the environment bundle exec would give
 * it. relaunch.c holds how bin/ruby hands an app's own program back to the
 * app's launcher, and windows_relaunch.c how a Windows runtime's
 * ruby.exe and rubyw.exe do.
 */

#ifndef FLEDGE_LAUNCHER_H
#define FLEDGE_LAUNCHER_H

#include <stddef.h>

/*
 * The exit statuses of a launcher that cannot start its app, from
 * sysexits(3): EX_NOINPUT when the program the app runs, or the
 * fledge.cfg that names it, is missing, EX_OSFILE when a library the app's
 * gems load from the Linux distribution is not on the computer, or the
 * computer's macOS is older than the app's, and EX_SOFTWARE when
 * anything else about the app or its runtime is broken. An app's own failures exit with
 * the app's status instead, as under ruby.
 */
enum { FLEDGE_EXIT_NO_APP = 66, FLEDGE_EXIT_SOFTWARE = 70, FLEDGE_EXIT_OSFILE = 72 };

/*
 * Whether the environment variable name (or "NAME=value" entry) is one
 * the launcher removes before Ruby starts (scrub.c). ignore_case is
 * nonzero on Windows, whose variable names ignore ASCII case.
 */
int fledge_is_scrubbed(const char *name, int ignore_case);

/*
 * The Ruby code that gives an app with a Gemfile bundle exec's
 * environment, built over the person's own (bundler.c), as a new
 * NUL-terminated string for rb_eval_string_protect. variables holds the
 * length bytes of the variables the launcher set aside, each "NAME=value"
 * followed by a NUL. Returns NULL when out of memory.
 */
char *fledge_bundle_environment_code(const char *variables, size_t length);

/*
 * The Ruby code that puts the bin folder of the app's Ruby first on
 * PATH, as a developer's shell has it for ruby main.rb or bundle exec
 * (bundler.c), for every app, before Bundler loads.
 */
extern const char fledge_ruby_on_path_code[];

/*
 * Writes into code, which holds size bytes, the Ruby that requires
 * Bundler, when setup is 0, or that has it set up the app's gems, when
 * setup is 1, by their paths, as bundle exec's RUBYOPT requires
 * bundler/setup (bundler.c): the runtime's own Bundler when version is
 * NULL, and otherwise the Bundler of that version that fledge build
 * installed in the runtime's gem folder. Returns 0, or -1 when
 * the code does not fit.
 */
int fledge_bundler_code(char *code, size_t size, const char *version, int setup);

/* Room enough for the code fledge_bundler_code writes. */
#define FLEDGE_BUNDLER_CODE_MAX 2048

/* The file beside the launcher that says what the app runs (config.c). */
#define FLEDGE_CONFIG "fledge.cfg"

/*
 * The one value of fledge.cfg's ruby, and the folder of an app that a
 * program with it must be in. Such a program has no Ruby beside it, and
 * runs on the Ruby of the app two folders above its own: Fledge, as an
 * app built with build-tools has it.
 */
#define FLEDGE_OUTER_RUBY "../.."
#define FLEDGE_TOOL_FOLDER "tools/fledge"

/* The longest identifier fledge.cfg may name: an AppUserModelID's limit. */
#define FLEDGE_IDENTIFIER_MAX 128

/*
 * What fledge.cfg says: the program to run, and the Gemfile to set up
 * first, or NULL for none, each relative to the app folder with / between
 * folders, the version of the Bundler that sets it up, or NULL for the
 * runtime's own, the app's reverse-DNS identifier, or NULL for none, and the
 * libraries its gems load from the Linux distribution, between spaces, or
 * NULL for none, the typelibs they load from it, NAMESPACE-VERSION between
 * spaces, or NULL for none, and the DLLs of Microsoft's Visual C++ runtime
 * its gems need from System32, between spaces, or NULL for none,
 * macos_minimum the oldest macOS the app runs on, when that is newer than
 * the runtime's, or NULL. ruby is
 * FLEDGE_OUTER_RUBY for a program that runs on the Ruby of the app it is
 * in, or NULL for one with its Ruby beside it.
 */
struct fledge_config {
    const char *entry;
    const char *gemfile;
    const char *bundler;
    const char *identifier;
    const char *system_libraries;
    const char *system_typelibs;
    const char *visual_c_runtime;
    const char *macos_minimum;
    const char *ruby;
};

/*
 * What fledge_parse_config returns when fledge.cfg holds a section for
 * each of several programs, and none for this one.
 */
enum { FLEDGE_CONFIG_NO_PROGRAM = 1 };

/*
 * Whether two program names are the same, as same_name compares them:
 * ignoring case, as the file systems of Windows and macOS do.
 */
typedef int (*fledge_same_name)(const char *one, const char *other);

/* The names compared byte by byte, ignoring ASCII case (config.c). */
int fledge_same_ascii_name(const char *one, const char *other);

/*
 * Reads fledge.cfg's NUL-terminated text, changing it in place, into
 * config, whose strings point into text. A file of several programs has
 * a section for each, headed [NAME]; this reads the one whose NAME is
 * program, as same_name compares them, or none when program is NULL.
 * Returns 0; FLEDGE_CONFIG_NO_PROGRAM when the file has sections and
 * none is program's; or -1 with problem set to what is wrong, as words
 * that follow "fledge.cfg ".
 */
int fledge_parse_config(char *text, const char *program, fledge_same_name same_name, struct fledge_config *config,
                        const char **problem);

#ifndef _WIN32
/*
 * Writes the absolute, symlink-free path of the running executable into
 * out, which holds size bytes. Returns 0, or -1 with errno set.
 */
int fledge_executable_path(char *out, size_t size);

#ifdef __APPLE__
/*
 * Writes this computer's macOS version, such as "27.2.1", into out, which
 * holds size bytes (darwin.c). Returns 0, or -1 with errno set.
 */
int fledge_macos_version(char *out, size_t size);

/*
 * Whether the version found is older than the version needed, comparing
 * their numbers between periods in turn, with a number that is missing
 * as 0 (darwin.c).
 */
int fledge_older_version(const char *found, const char *needed);

/*
 * On macOS, when Launch Services started this bundle with documents,
 * sets paths to their paths, in the order the event lists them, and
 * returns how many; otherwise sets paths to NULL and returns 0
 * (documents.c). The paths live as long as the process.
 */
int fledge_launch_documents(char ***paths);

/*
 * Writes into out, which holds size bytes, the line the launcher prints
 * when Launch Services sends it no event within seconds, with
 * ReceiveNextEvent's status, and returns snprintf's result (documents.c).
 */
int fledge_documents_give_up_message(char *out, size_t size, double seconds, int status);
#endif

#ifdef __linux__
/*
 * Whether this computer's loader loads each of the libraries names lists,
 * between spaces, as it would for a gem's extension (linux.c). Returns 0,
 * or -1 with the first it could not load in library and the loader's
 * reason in reason, each NUL-terminated within size bytes.
 */
int fledge_find_system_libraries(const char *names, char *library, char *reason, size_t size);

/*
 * Whether libgirepository-1.0 loads each of the typelibs names lists,
 * NAMESPACE-VERSION between spaces, with the typelibs each needs, as it
 * would for a gem (linux.c). Returns 0; -1 with the first it could not
 * load in typelib and libgirepository's reason in reason; or -2 with the
 * library's own name in typelib and the loader's reason in reason when
 * libgirepository-1.0 itself does not load; each NUL-terminated within
 * size bytes.
 */
int fledge_find_system_typelibs(const char *names, char *typelib, char *reason, size_t size);
#endif

#endif

/*
 * In the runtime's own Ruby, bin/ruby or ruby\bin\ruby.exe and
 * rubyw.exe: when argv[1] is the program a launcher of this app runs,
 * runs that launcher with the arguments after it, and does not return;
 * otherwise returns, and the program is plain Ruby. On macOS and Linux
 * the launcher replaces this program, with execv (relaunch.c); on
 * Windows, which has no exec that keeps the process, this program waits
 * for it and exits with its status (windows_relaunch.c), and must be
 * called after ruby_sysinit, whose argv it reads.
 */
void fledge_relaunch(int argc, char **argv);

#ifdef _WIN32
/*
 * Bytes every Windows launcher holds (windows.c), by which ruby.exe
 * tells the app's launcher from another program beside it, such as an
 * installer's uninstall.exe (windows_relaunch.c).
 */
#define FLEDGE_LAUNCHER_MARK "Fledge launcher: runs the program fledge.cfg names"

/*
 * In a Windows runtime's ruby.exe and rubyw.exe: keeps every DLL loaded
 * by name to System32, the folders a DLL names for itself, and
 * the program's own folder, as the launcher does
 * (windows.c, add_ruby_bin), so a Ruby the app starts loads what the
 * app's own Ruby loads (windows_relaunch.c).
 */
void fledge_limit_dll_search(void);
#endif

#endif
