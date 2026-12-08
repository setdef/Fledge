#include <ruby.h>

#include "tally.h"

/* Tally.sum(numbers): the sum of an Array of Integers, from libtally. */
static VALUE
tally_rb_sum(VALUE self, VALUE numbers)
{
    Check_Type(numbers, T_ARRAY);
    long count = RARRAY_LEN(numbers);
    long *values = ALLOCA_N(long, count);
    for (long i = 0; i < count; i++) {
        values[i] = NUM2LONG(rb_ary_entry(numbers, i));
    }
    return LONG2NUM(tally_sum(values, (size_t)count));
}

void
Init_tally_native(void)
{
    VALUE tally = rb_define_module("Tally");
    rb_define_module_function(tally, "sum", tally_rb_sum, 1);
}
