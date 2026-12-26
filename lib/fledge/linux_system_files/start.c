/* Where a program for ARM64 Linux starts, in place of the crt1.o and Scrt1.o
 * of glibc 2.28, whose start code (sysdeps/aarch64/start.S) is under the LGPL
 * with no exception for linking, so an app that hasn't opted in to such a
 * license can't hold it (ADR 111). A gem's build may leave a program beside
 * its extension, as sqlite3's leaves SQLite's shell.
 *
 * It calls glibc as the ABI of ARM64 Linux has a program do. What it hands on,
 * __libc_csu_init, is in the libc_nonshared.a of the same glibc, whose license
 * has the exception, and runs the program's constructors. glibc 2.34 and later
 * have no use for it, and still call one that a program gives.
 *
 * Fledge::LinuxSystemFiles compiles this file with llvm-mingw's clang.
 */
extern int main(int, char **, char **);
extern void __libc_csu_init(int, char **, char **);
extern void __libc_csu_fini(void);
extern int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(int, char **, char **),
                             void (*)(void), void (*)(void), void *);

/* The kernel leaves the number of arguments on the stack, and the arguments
 * after it. */
__attribute__((used, noreturn, visibility("hidden"))) void
fledge_start(long *stack, void (*loaders_exit)(void))
{
    __libc_start_main(main, (int)stack[0], (char **)(stack + 1), __libc_csu_init, __libc_csu_fini, loaders_exit, stack);
    __builtin_trap();
}

/* The loader leaves a function to call at exit in x0. A frame pointer and a
 * return address of zero end a debugger's list of calls. */
__asm__(".text\n"
        ".globl _start\n"
        ".type _start, %function\n"
        "_start:\n"
        "    mov x1, x0\n"
        "    mov x0, sp\n"
        "    mov x29, #0\n"
        "    mov x30, #0\n"
        "    b fledge_start\n");
