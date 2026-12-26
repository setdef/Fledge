/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * Finds the launcher, and this computer's version, on macOS.
 *
 * dyld records the path the executable was loaded from, which
 * _NSGetExecutablePath returns (dyld(3)). That path may still go
 * through symlinks, such as a link someone put on their PATH, so
 * realpath resolves it to the runtime folder the file really lives in.
 */

#include "launcher.h"

#include <errno.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

/* The kernel's answer, rather than SystemVersion.plist, which macOS can
 * show a program as another version. */
int
fledge_macos_version(char *out, size_t size)
{
    return sysctlbyname("kern.osproductversion", out, &size, NULL, 0);
}

int
fledge_older_version(const char *found, const char *needed)
{
    while (*found != '\0' || *needed != '\0') {
        char *found_end;
        char *needed_end;
        unsigned long have = strtoul(found, &found_end, 10);
        unsigned long want = strtoul(needed, &needed_end, 10);

        if (have != want) return have < want;
        found = *found_end == '.' ? found_end + 1 : found_end;
        needed = *needed_end == '.' ? needed_end + 1 : needed_end;
    }
    return 0;
}

int
fledge_executable_path(char *out, size_t size)
{
    char loaded[PATH_MAX];
    uint32_t loaded_size = sizeof loaded;
    char resolved[PATH_MAX];

    if (_NSGetExecutablePath(loaded, &loaded_size) != 0) {
        errno = ENAMETOOLONG;
        return -1;
    }
    if (realpath(loaded, resolved) == NULL) return -1;
    if (strlen(resolved) >= size) {
        errno = ENAMETOOLONG;
        return -1;
    }
    strcpy(out, resolved);
    return 0;
}
