#include <ruby.h>

#include "abacus.h"

void Init_ledger_native(void) {
    rb_define_const(rb_define_module("Ledger"), "ABACUS_VERSION", rb_str_new_cstr(abacus_version()));
}
