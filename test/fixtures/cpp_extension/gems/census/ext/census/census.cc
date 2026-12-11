/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT-0
 */
#include <ruby.h>

#include <map>
#include <sstream>
#include <stdexcept>
#include <string>

// The words of +text+ and how many times each occurs, in the order std::map
// keeps them; throws std::invalid_argument for a text of no words.
static std::map<std::string, long>
count_words(const char *text)
{
    std::map<std::string, long> counts;
    std::istringstream words(text);
    std::string word;
    while (words >> word) ++counts[word];
    if (counts.empty()) throw std::invalid_argument("no words");
    return counts;
}

// Ruby's longjmp, which rb_raise does, skips the destructors of every C++
// object in scope, so each function below ends its C++ scope before it
// raises, carrying the reason in a Ruby string.
static VALUE
tally(VALUE, VALUE text)
{
    const char *chars = StringValueCStr(text);
    VALUE hash = rb_hash_new();
    VALUE reason = Qnil;
    try {
        for (const auto &entry : count_words(chars))
            rb_hash_aset(hash, rb_str_new_cstr(entry.first.c_str()), LONG2NUM(entry.second));
    } catch (const std::invalid_argument &error) {
        reason = rb_str_new_cstr(error.what());
    }
    if (!NIL_P(reason)) rb_exc_raise(rb_exc_new_str(rb_eArgError, reason));
    return hash;
}

static VALUE
count_of(VALUE, VALUE text, VALUE word)
{
    const char *chars = StringValueCStr(text);
    const char *wanted = StringValueCStr(word);
    VALUE reason = Qnil;
    try {
        return LONG2NUM(count_words(chars).at(wanted));
    } catch (const std::out_of_range &) {
        return Qnil;
    } catch (const std::invalid_argument &error) {
        reason = rb_str_new_cstr(error.what());
    }
    rb_exc_raise(rb_exc_new_str(rb_eArgError, reason));
}

extern "C" void
Init_census(void)
{
    VALUE census = rb_define_module("Census");
    rb_define_singleton_method(census, "tally", RUBY_METHOD_FUNC(tally), 1);
    rb_define_singleton_method(census, "count_of", RUBY_METHOD_FUNC(count_of), 2);
}
