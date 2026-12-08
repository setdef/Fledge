#include <ruby.h>
#include <string.h>

/*
 * Kiln.folder(cpu, os): "CPU-OS", with arm64 spelled aarch64, and an OS
 * that names Darwin or Linux spelled darwin or linux, as ffi spells
 * FFI::Platform::ARCH and OS.
 */
static VALUE
kiln_folder(VALUE self, VALUE cpu, VALUE os)
{
    const char *cpu_name = StringValueCStr(cpu);
    const char *os_name = StringValueCStr(os);
    if (strcmp(cpu_name, "arm64") == 0) {
        cpu_name = "aarch64";
    }
    if (strncmp(os_name, "darwin", 6) == 0) {
        os_name = "darwin";
    }
    else if (strstr(os_name, "linux") != NULL) {
        os_name = "linux";
    }
    return rb_sprintf("%s-%s", cpu_name, os_name);
}

void
Init_kiln_native(void)
{
    VALUE kiln = rb_define_module("Kiln");
    rb_define_module_function(kiln, "folder", kiln_folder, 2);
}
