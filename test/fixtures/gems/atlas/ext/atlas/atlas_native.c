#include <ruby.h>

#include <girepository.h>

static VALUE typelib_not_found;

/* Loads the typelib of NAMESPACE at VERSION from wherever libgirepository
 * finds it, and returns whether it defines NAME. */
static VALUE
atlas_defines(VALUE self, VALUE namespace_, VALUE version, VALUE name)
{
    GError *error = NULL;
    GIRepository *repository = g_irepository_get_default();
    if (!g_irepository_require(repository, StringValueCStr(namespace_), StringValueCStr(version), 0, &error)) {
        VALUE message = rb_str_new_cstr(error->message);
        g_error_free(error);
        rb_exc_raise(rb_exc_new_str(typelib_not_found, message));
    }
    GIBaseInfo *info = g_irepository_find_by_name(repository, StringValueCStr(namespace_), StringValueCStr(name));
    if (!info) return Qfalse;
    g_base_info_unref(info);
    return Qtrue;
}

void
Init_atlas_native(void)
{
    VALUE atlas = rb_define_module("Atlas");
    typelib_not_found = rb_define_class_under(atlas, "TypelibNotFound", rb_eStandardError);
    rb_define_module_function(atlas, "native_defines", atlas_defines, 3);
}
