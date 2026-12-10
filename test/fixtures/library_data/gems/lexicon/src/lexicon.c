/*
 * A library that reads data files in the two ways a toolkit's library
 * does: from the data/ folder beside the file that holds it, which it
 * finds from that file's own path, and from the folder that the
 * environment variable LEXICON_LIBRARY names.
 */
#ifndef _WIN32
#define _GNU_SOURCE
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#define EXPORT __declspec(dllexport)
#else
#include <dlfcn.h>
#define EXPORT __attribute__((visibility("default")))
#endif

#define PATH_SIZE 4096
#define BESIDE_LIBRARY "/data/"

/* Writes the path of the file that holds this library into +path+. */
static int
own_path(char *path, size_t size)
{
#ifdef _WIN32
    HMODULE module;
    DWORD length;
    if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (LPCSTR)own_path, &module))
        return 0;
    length = GetModuleFileNameA(module, path, (DWORD)size);
    return length > 0 && length < size;
#else
    Dl_info info;
    if (!dladdr((void *)own_path, &info) || info.dli_fname == NULL || strlen(info.dli_fname) >= size)
        return 0;
    strcpy(path, info.dli_fname);
    return 1;
#endif
}

/* Writes the value of the environment variable +name+ into +value+. */
static int
variable(const char *name, char *value, size_t size)
{
#ifdef _WIN32
    DWORD length = GetEnvironmentVariableA(name, value, (DWORD)size);
    return length > 0 && length < size;
#else
    const char *found = getenv(name);
    if (found == NULL || strlen(found) >= size)
        return 0;
    strcpy(value, found);
    return 1;
#endif
}

/* Reads the file at +path+ into +out+ and returns its length, or -1. */
static int
contents(const char *path, char *out, int size)
{
    size_t length;
    FILE *file = fopen(path, "rb");
    if (file == NULL)
        return -1;
    length = fread(out, 1, (size_t)size, file);
    fclose(file);
    return (int)length;
}

/* Reads the file +name+ of the data folder beside this library into +out+,
 * which holds +size+ bytes, and returns its length, or -1. */
EXPORT int
lexicon_beside_library(const char *name, char *out, int size)
{
    char path[PATH_SIZE];
    char *separator;
    if (!own_path(path, sizeof path))
        return -1;
    separator = strrchr(path, '/');
#ifdef _WIN32
    if (separator == NULL || strrchr(path, '\\') > separator)
        separator = strrchr(path, '\\');
#endif
    if (separator == NULL || strlen(path) + strlen(BESIDE_LIBRARY) + strlen(name) >= sizeof path)
        return -1;
    strcpy(separator, BESIDE_LIBRARY);
    strcat(path, name);
    return contents(path, out, size);
}

/* Reads the file +name+ of the folder that LEXICON_LIBRARY names into +out+,
 * which holds +size+ bytes, and returns its length, or -1. */
EXPORT int
lexicon_by_environment(const char *name, char *out, int size)
{
    char path[PATH_SIZE];
    size_t length;
    if (!variable("LEXICON_LIBRARY", path, sizeof path))
        return -1;
    length = strlen(path);
    if (length + 1 + strlen(name) >= sizeof path)
        return -1;
    path[length] = '/';
    strcpy(path + length + 1, name);
    return contents(path, out, size);
}
