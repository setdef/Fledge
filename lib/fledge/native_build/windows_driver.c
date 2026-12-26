/* Each tool of a gem's build for Windows on a Windows computer with the
 * other processor: one of llvm-mingw's programs, in the place of MSYS2's.
 * compiler_driver.sh is the same for macOS and Linux, and has the reason for
 * each thing done here. A program does it because Windows starts no script
 * by the name of a compiler.
 *
 * Fledge::NativeBuild::WindowsTools compiles it, copies it to each tool's
 * name, and defines FOLDER, the folder of llvm-mingw's programs, TRIPLE, and
 * DLLS as wide strings.
 */
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

#define UNWANTED L"-Wl,--no-as-needed"
#define FLAGS                                                                                                          \
    L" -Wno-unknown-warning-option -Wno-dll-attribute-on-redeclaration -Wno-unused-command-line-argument"              \
    L" -Wl,--strip-debug"

/* What follows the program's name on the command line, as it was given, so
 * that no argument is quoted twice. */
static wchar_t *
arguments(void)
{
    wchar_t *line = _wcsdup(GetCommandLineW());
    int quoted = 0;
    while (*line && (quoted || (*line != L' ' && *line != L'\t'))) {
        if (*line == L'"') quoted = !quoted;
        line++;
    }
    while (*line == L' ' || *line == L'\t') line++;
    return line;
}

/* The name this program was started by, without its folder and .exe, or the
 * triple a configure script puts before it. */
static wchar_t *
own_name(void)
{
    static wchar_t path[32768];
    GetModuleFileNameW(NULL, path, 32768);
    wchar_t *name = wcsrchr(path, L'\\') + 1;
    wchar_t *end = wcsrchr(name, L'.');
    if (end) *end = 0;
    size_t triple = wcslen(TRIPLE);
    return wcsncmp(name, TRIPLE, triple) == 0 ? name + triple + 1 : name;
}

static const wchar_t *
compiler(const wchar_t *name)
{
    if (!wcscmp(name, L"cc") || !wcscmp(name, L"gcc") || !wcscmp(name, L"clang")) return L"clang";
    if (!wcscmp(name, L"c++") || !wcscmp(name, L"g++") || !wcscmp(name, L"clang++")) return L"clang++";
    return NULL;
}

/* Adds text to line, which has room for the longest command Windows takes. */
static void
add(wchar_t *line, const wchar_t *text)
{
    if (wcslen(line) + wcslen(text) >= 32767) {
        fputs("the command is longer than Windows takes\n", stderr);
        exit(1);
    }
    wcscat(line, text);
}

static void
add_folder(wchar_t *line, const wchar_t *folder)
{
    add(line, L" \"-L");
    add(line, folder);
    add(line, L"\"");
}

/* Adds the program that tool names: llvm-mingw has each after the triple,
 * but for two that are shell scripts there. */
static void
add_program(wchar_t *line, const wchar_t *tool)
{
    add(line, L"\"" FOLDER L"\\");
    if (!wcscmp(tool, L"ld")) {
        add(line, wcsncmp(TRIPLE, L"aarch64", 7) == 0 ? L"ld.lld.exe\" -m arm64pe" : L"ld.lld.exe\" -m i386pep");
        return;
    }
    add(line, wcscmp(tool, L"objdump") ? TRIPLE L"-" : L"llvm-");
    add(line, tool);
    add(line, L".exe\"");
}

int
wmain(void)
{
    static wchar_t line[32768];
    wchar_t *name = own_name();
    wchar_t *given = arguments();
    const wchar_t *tool = compiler(name);

    /* mini_portile2 would read the end of a text file's line as a part of the
     * target's name. */
    _setmode(_fileno(stdout), _O_BINARY);
    _setmode(_fileno(stderr), _O_BINARY);
    if (tool && !wcscmp(given, L"-dumpmachine")) {
        wprintf(L"%ls\n", TRIPLE);
        return 0;
    }
    if (tool && !wcscmp(given, L"-v")) {
        fwprintf(stderr, L"clang version of llvm-mingw\nTarget: %ls\nThread model: posix\n", TRIPLE);
        return 0;
    }
    if (!tool) tool = wcsncmp(name, L"llvm-", 5) == 0 ? name + 5 : name;
    add_program(line, tool);
    if (compiler(name)) {
        for (wchar_t *found; (found = wcsstr(given, UNWANTED));) wmemset(found, L' ', wcslen(UNWANTED));
        add(line, FLAGS);
    }
    add(line, L" ");
    add(line, given);
    if (compiler(name)) {
        wchar_t *folders = _wgetenv(L"LIBRARY_PATH");
        wchar_t *rest = NULL;
        for (wchar_t *each = folders ? wcstok(_wcsdup(folders), L";", &rest) : NULL; each;
             each = wcstok(NULL, L";", &rest))
            add_folder(line, each);
        add_folder(line, DLLS);
    }

    STARTUPINFOW start = {.cb = sizeof(start)};
    PROCESS_INFORMATION process;
    if (!CreateProcessW(NULL, line, NULL, NULL, TRUE, 0, NULL, NULL, &start, &process)) {
        fwprintf(stderr, L"could not run %ls (error %lu)\n", line, GetLastError());
        return 1;
    }
    WaitForSingleObject(process.hProcess, INFINITE);
    DWORD status = 1;
    GetExitCodeProcess(process.hProcess, &status);
    return (int)status;
}
