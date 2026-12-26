/* Each tool of a gem's build for another platform on a Windows computer: one
 * of llvm-mingw's programs, in the place of the platform's or MSYS2's.
 * compiler_driver.sh is the same for macOS and Linux, and has the reason for
 * each thing done here. A program does it because Windows starts no script by
 * the name of a compiler.
 *
 * Fledge::NativeBuild::ToolPrograms compiles it once, copies it to each tool's
 * name, and writes tools.h, which defines TRIPLE and TOOLS: for each name, the
 * command it starts, and what a compiler or a wrapper of rustc needs beside.
 */
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

enum kind { PLAIN, COMPILER, RUSTC };

struct tool {
    const wchar_t *name;
    enum kind kind;
    const wchar_t *command;
    /* A compiler's: the folder that a link searches last, and an option that
     * is passed over. rustc's wrapper's: the words of a command line that
     * compiles for the target, and what is added to such a one. */
    const wchar_t *first;
    const wchar_t *second;
};

#include "tools.h"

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

/* The tool whose name this program was started by. */
static const struct tool *
own_tool(void)
{
    static wchar_t path[32768];
    GetModuleFileNameW(NULL, path, 32768);
    wchar_t *name = wcsrchr(path, L'\\') + 1;
    wchar_t *end = wcsrchr(name, L'.');
    if (end) *end = 0;
    for (size_t i = 0; i < sizeof(TOOLS) / sizeof(TOOLS[0]); i++)
        if (!_wcsicmp(name, TOOLS[i].name)) return &TOOLS[i];
    fwprintf(stderr, L"%ls is no tool of a gem's build\n", name);
    exit(1);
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

/* Adds to line the folders of LIBRARY_PATH for a link to search, and then
 * last, unless it is empty. */
static void
add_folders(wchar_t *line, const wchar_t *last)
{
    wchar_t *folders = _wgetenv(L"LIBRARY_PATH");
    wchar_t *rest = NULL;
    for (wchar_t *each = folders ? wcstok(_wcsdup(folders), L";", &rest) : NULL; each; each = wcstok(NULL, L";", &rest))
        add_folder(line, each);
    if (*last) add_folder(line, last);
}

int
wmain(void)
{
    static wchar_t line[32768];
    const struct tool *tool = own_tool();
    wchar_t *given = arguments();

    /* mini_portile2 would read the end of a text file's line as a part of the
     * target's name. */
    _setmode(_fileno(stdout), _O_BINARY);
    _setmode(_fileno(stderr), _O_BINARY);
    if (tool->kind == COMPILER && !wcscmp(given, L"-dumpmachine")) {
        wprintf(L"%ls\n", TRIPLE);
        return 0;
    }
    if (tool->kind == COMPILER && !wcscmp(given, L"-v")) {
        fwprintf(stderr, L"clang version of llvm-mingw\nTarget: %ls\nThread model: posix\n", TRIPLE);
        return 0;
    }

    add(line, tool->command);
    if (tool->kind == COMPILER) {
        for (wchar_t *found; *tool->second && (found = wcsstr(given, tool->second));)
            wmemset(found, L' ', wcslen(tool->second));
        add(line, FLAGS);
    }
    if (*line) add(line, L" ");
    add(line, given);
    if (tool->kind == COMPILER) add_folders(line, tool->first);
    if (tool->kind == RUSTC && wcsstr(given, tool->first)) add(line, tool->second);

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
