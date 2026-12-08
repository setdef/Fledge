/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT-0
 */

#include <ruby.h>
#include <ruby/encoding.h>
#include <windows.h>

/* Exported by MSVCP140.dll, and declared in the xtimec.h of Microsoft's
 * C++ standard library. */
__declspec(dllimport) long long __cdecl _Query_perf_frequency(void);

/* MsvcClock.frequency: the performance counter's ticks a second, from
 * MSVCP140.dll. */
static VALUE
msvc_clock_frequency(VALUE self)
{
    return LL2NUM(_Query_perf_frequency());
}

/* MsvcClock.loaded_from(name): the path of the file Windows loaded the
 * DLL named name from, or nil when the process has not loaded it. */
static VALUE
msvc_clock_loaded_from(VALUE self, VALUE name)
{
    static WCHAR path[32768];
    static char utf8[3 * 32768];
    HMODULE module = GetModuleHandleA(StringValueCStr(name));
    DWORD length;
    int size;

    if (module == NULL) {
        return Qnil;
    }
    length = GetModuleFileNameW(module, path, sizeof path / sizeof path[0]);
    size = WideCharToMultiByte(CP_UTF8, 0, path, (int)length, utf8, (int)sizeof utf8, NULL, NULL);
    return rb_utf8_str_new(utf8, size);
}

void
Init_msvc_clock(void)
{
    VALUE module = rb_define_module("MsvcClock");
    rb_define_module_function(module, "frequency", msvc_clock_frequency, 0);
    rb_define_module_function(module, "loaded_from", msvc_clock_loaded_from, 1);
}
