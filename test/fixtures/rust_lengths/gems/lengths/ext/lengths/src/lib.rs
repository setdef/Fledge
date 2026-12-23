// SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
// SPDX-License-Identifier: MIT-0

//! The extension of test/fixtures/rust_lengths, which declares the few
//! functions of Ruby's C API it calls, with rb_len_t as wide as a
//! pointer, as Outfit's rubies have it on every platform, where long is
//! 4 bytes on Windows: the width it gives rb_len_t, and two calls whose
//! results differ when that width is not Ruby's, one that passes a
//! negative length and one that returns lengths through pointers.

#![allow(non_camel_case_types, non_snake_case)]

use std::ffi::{c_char, c_int, c_long};
use std::mem::{size_of, transmute};

type VALUE = usize;

type rb_len_t = isize;

extern "C" {
    fn rb_define_module(name: *const c_char) -> VALUE;
    fn rb_define_module_function(module: VALUE, name: *const c_char, function: unsafe extern "C" fn() -> VALUE, arity: c_int);
    fn rb_int2inum(number: isize) -> VALUE;
    fn rb_num2long(number: VALUE) -> c_long;
    fn rb_ary_new() -> VALUE;
    fn rb_ary_push(array: VALUE, item: VALUE) -> VALUE;
    fn rb_ary_entry(array: VALUE, offset: rb_len_t) -> VALUE;
    fn rb_range_beg_len(range: VALUE, beginning: *mut rb_len_t, length: *mut rb_len_t, total: rb_len_t, error: c_int) -> VALUE;
}

/// The bytes of rb_len_t, as this extension declares it.
unsafe extern "C" fn width(_module: VALUE) -> VALUE {
    rb_int2inum(size_of::<rb_len_t>() as isize)
}

/// The element of `array` at -1, which Ruby finds only if the -1 reaches
/// it as the width it reads.
unsafe extern "C" fn last(_module: VALUE, array: VALUE) -> VALUE {
    rb_ary_entry(array, -1)
}

/// Two lengths, each with a canary right after it, which Ruby's write
/// of a wider length than this extension declares reaches. Each starts at
/// -1, so that a narrower write leaves half of it.
#[repr(C)]
struct Span {
    beginning: rb_len_t,
    after_beginning: u32,
    length: rb_len_t,
    after_length: u32,
}

const CANARY: u32 = 0x7eadbeef;

/// The beginning and length rb_range_beg_len gives for `range` over
/// `total` elements, and 1 if both canaries are as they were, else 0.
unsafe extern "C" fn span(_module: VALUE, range: VALUE, total: VALUE) -> VALUE {
    let mut span = Span { beginning: -1, after_beginning: CANARY, length: -1, after_length: CANARY };
    rb_range_beg_len(range, &mut span.beginning, &mut span.length, rb_num2long(total) as rb_len_t, 1);
    let whole = span.after_beginning == CANARY && span.after_length == CANARY;
    let result = rb_ary_new();
    rb_ary_push(result, rb_int2inum(span.beginning as isize));
    rb_ary_push(result, rb_int2inum(span.length as isize));
    rb_ary_push(result, rb_int2inum(whole as isize));
    result
}

/// The ABI version of the development build of Ruby this was built for,
/// which that Ruby checks before it loads the extension.
#[cfg(ruby_abi_version)]
#[no_mangle]
pub extern "C" fn ruby_abi_version() -> u64 {
    include!(concat!(env!("OUT_DIR"), "/abi.rs"))
}

#[no_mangle]
pub extern "C" fn Init_lengths() {
    unsafe {
        let module = rb_define_module(c"Lengths".as_ptr());
        let width = transmute::<unsafe extern "C" fn(VALUE) -> VALUE, unsafe extern "C" fn() -> VALUE>(width);
        let last = transmute::<unsafe extern "C" fn(VALUE, VALUE) -> VALUE, unsafe extern "C" fn() -> VALUE>(last);
        let span = transmute::<unsafe extern "C" fn(VALUE, VALUE, VALUE) -> VALUE, unsafe extern "C" fn() -> VALUE>(span);
        rb_define_module_function(module, c"width".as_ptr(), width, 0);
        rb_define_module_function(module, c"last".as_ptr(), last, 1);
        rb_define_module_function(module, c"span".as_ptr(), span, 2);
    }
}
