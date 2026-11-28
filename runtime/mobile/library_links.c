/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * The links from where an Android app's Ruby looks for a file to the
 * native library the package installer extracted for it (mobile.h,
 * fledge_link_libraries). The installer extracts only lib/ABI/lib*.so
 * entries, into a folder whose name changes with each install, so a
 * library cannot sit at the path Ruby looks for it: a link there,
 * remade whenever the folder moves, as fledge_ruby_link_program makes
 * ROOT/bin/ruby, takes its place. ROOT/fledge.links, which fledge android project
 * writes, lists them, a line each: the ABI, the library's file name, and
 * the path under ROOT, separated by tabs.
 *
 * And the files a gem's build left for one ABI alone, such as data an
 * extconf.rb writes for its target, which one fledge.zip carries for
 * every ABI under ROOT/.fledge-abi/ABI/PATH, since Android packs no
 * asset for one ABI (mobile.h, fledge_place_abi_files). ROOT/fledge.files,
 * which fledge android project writes, lists them, a line each: the ABI and the
 * path, separated by a tab. The app's own ABI's copy is moved to its
 * path once, at the first start after the app unpacked its Ruby, so a
 * regular file stands there, as on a desktop.
 *
 * And the library of the extensions linked into the app,
 * libfledgeext.so, which the runtime opens itself before Ruby boots
 * (fledge_load_extensions), so that its constructor registers them
 * whether or not the app's host loads it by name: a host that does
 * loads the same file, which the linker opens once.
 */

#include "mobile.h"

#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define FLEDGE_LINKS "fledge.links"
#define FLEDGE_FILES "fledge.files"
#define FLEDGE_ABI_FILES ".fledge-abi"
#define FLEDGE_EXTENSIONS "libfledgeext.so"

/* Nonzero when the length bytes at name are a file's name: not empty, ".", or "..". */
static int
named(const char *name, size_t length)
{
    return length != 0 && !(length == 1 && name[0] == '.') && !(length == 2 && strncmp(name, "..", 2) == 0);
}

/* Nonzero when path stays below ROOT: relative, with no empty, ".", or ".." part. */
static int
inside(const char *path)
{
    if (path[0] == '/') return 0;
    for (const char *part = path;; part++) {
        size_t length = strcspn(part, "/");
        if (!named(part, length)) return 0;
        part += length;
        if (*part == '\0') return 1;
    }
}

/* Makes each folder above the file at path, below its first skip bytes, which exist. */
static int
make_parents(char *path, size_t skip)
{
    for (char *slash = strchr(path + skip, '/'); slash != NULL; slash = strchr(slash + 1, '/')) {
        *slash = '\0';
        int made = mkdir(path, 0755) == 0 || errno == EEXIST;
        *slash = '/';
        if (!made) return -1;
    }
    return 0;
}

/* Links root/path to folder/library, through a fresh link renamed into place; 0 when it is, -1 when not. */
static int
link_one(const char *root, const char *folder, const char *library, const char *path)
{
    char link[PATH_MAX];
    char fresh[PATH_MAX];
    char target[PATH_MAX];
    char current[PATH_MAX];
    struct stat status;

    if (!inside(path) || strchr(library, '/') != NULL || !named(library, strlen(library))) {
        fprintf(
            stderr,
            "fledge_ruby_run: %s names %s for %s, which is not a library in the app's native library folder and a path "
            "inside its Ruby\n",
            FLEDGE_LINKS, library, path);
        return -1;
    }
    if (snprintf(link, sizeof link, "%s/%s", root, path) >= (int)sizeof link ||
        snprintf(fresh, sizeof fresh, "%s.fledge-%d", link, (int)getpid()) >= (int)sizeof fresh ||
        snprintf(target, sizeof target, "%s/%s", folder, library) >= (int)sizeof target) {
        fprintf(stderr, "fledge_ruby_run: the path to %s is too long\n", path);
        return -1;
    }
    if (access(target, R_OK) != 0) {
        if (lstat(link, &status) == 0 && S_ISLNK(status.st_mode)) unlink(link);
        fprintf(
            stderr,
            "fledge_ruby_run: %s is not in the app's native library folder, %s, so %s cannot load: the package must "
            "be installed with its native libraries extracted\n",
            library, folder, path);
        return -1;
    }
    ssize_t length = readlink(link, current, sizeof current - 1);
    if (length >= 0) {
        current[length] = '\0';
        if (strcmp(current, target) == 0) return 0;
    }
    if (make_parents(link, strlen(root) + 1) != 0 || symlink(target, fresh) != 0 || rename(fresh, link) != 0) {
        fprintf(stderr, "fledge_ruby_run: could not link %s to %s: %s\n", link, target, strerror(errno));
        unlink(fresh);
        return -1;
    }
    return 0;
}

int
fledge_link_libraries(const char *root, const char *folder, const char *abi)
{
    char list[PATH_MAX];
    char line[3 * PATH_MAX];
    int failures = 0;

    if (snprintf(list, sizeof list, "%s/" FLEDGE_LINKS, root) >= (int)sizeof list) return 1;
    FILE *file = fopen(list, "r");
    if (file == NULL) return 0;
    while (fgets(line, sizeof line, file) != NULL) {
        line[strcspn(line, "\r\n")] = '\0';
        char *library = strchr(line, '\t');
        char *path = library != NULL ? strchr(library + 1, '\t') : NULL;
        if (path == NULL) {
            if (line[0] != '\0') failures++;
            continue;
        }
        *library++ = '\0';
        *path++ = '\0';
        if (strcmp(line, abi) == 0 && link_one(root, folder, library, path) != 0) failures++;
    }
    fclose(file);
    return failures;
}

/*
 * Moves root/.fledge-abi/abi/path to root/path, over the gem's own file
 * there; 0 when the ABI's file is at path, -1 when not. Where the ABI's
 * copy is gone and path holds a file, an earlier start, or another
 * process starting with it, moved it.
 */
static int
place_one(const char *root, const char *abi, const char *path)
{
    char from[PATH_MAX];
    char to[PATH_MAX];
    struct stat status;

    if (!inside(path)) {
        fprintf(stderr, "fledge_ruby_run: %s names %s, which is not a path inside the app's Ruby\n", FLEDGE_FILES,
                path);
        return -1;
    }
    if (snprintf(from, sizeof from, "%s/" FLEDGE_ABI_FILES "/%s/%s", root, abi, path) >= (int)sizeof from ||
        snprintf(to, sizeof to, "%s/%s", root, path) >= (int)sizeof to) {
        fprintf(stderr, "fledge_ruby_run: the path to %s is too long\n", path);
        return -1;
    }
    if (lstat(from, &status) != 0) {
        if (errno == ENOENT && lstat(to, &status) == 0) return 0;
        fprintf(stderr, "fledge_ruby_run: %s, which %s lists for %s, is not in the app's Ruby: %s\n", from,
                FLEDGE_FILES, abi, strerror(errno));
        return -1;
    }
    if (make_parents(to, strlen(root) + 1) != 0 || rename(from, to) != 0) {
        fprintf(stderr, "fledge_ruby_run: could not move %s to %s: %s\n", from, to, strerror(errno));
        return -1;
    }
    return 0;
}

int
fledge_place_abi_files(const char *root, const char *abi)
{
    char list[PATH_MAX];
    char line[2 * PATH_MAX];
    int failures = 0;

    if (snprintf(list, sizeof list, "%s/" FLEDGE_FILES, root) >= (int)sizeof list) return 1;
    FILE *file = fopen(list, "r");
    if (file == NULL) return 0;
    while (fgets(line, sizeof line, file) != NULL) {
        line[strcspn(line, "\r\n")] = '\0';
        char *path = strchr(line, '\t');
        if (path == NULL) {
            if (line[0] != '\0') failures++;
            continue;
        }
        *path++ = '\0';
        if (strcmp(line, abi) == 0 && place_one(root, abi, path) != 0) failures++;
    }
    fclose(file);
    return failures;
}

/*
 * Bionic opens a file it has opened already, under another name or
 * path, as the library it has, comparing device, inode, and offset
 * (find_loaded_library_by_inode, linker/linker.cpp at
 * android-16.0.0_r2), so a host's System.loadLibrary("fledgeext"),
 * before or after, opens the same one, and its constructor runs once.
 * Where folder is empty the native libraries are inside the APK, and
 * the linker finds the library by its name there, as System.loadLibrary
 * does; an app with no compiled extension has none, which is not a
 * failure, so nothing is said.
 */
int
fledge_load_extensions(const char *folder, const char *caller)
{
    char path[PATH_MAX];

    if (folder[0] == '\0') {
        (void)dlopen(FLEDGE_EXTENSIONS, RTLD_NOW);
        return 0;
    }
    if (snprintf(path, sizeof path, "%s/" FLEDGE_EXTENSIONS, folder) >= (int)sizeof path) {
        fprintf(stderr, "%s: the path to the app's extensions is too long\n", caller);
        return -1;
    }
    if (access(path, F_OK) != 0 || dlopen(path, RTLD_NOW) != NULL) return 0;
    fprintf(stderr, "%s: could not load the app's extensions: %s\n", caller, dlerror());
    return -1;
}
