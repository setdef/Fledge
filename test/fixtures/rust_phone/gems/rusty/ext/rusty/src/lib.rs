// SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
// SPDX-License-Identifier: MIT-0

//! The extension of test/fixtures/rust_phone, which declares the few
//! functions of Ruby's C API it calls: a sum in Rust, and the system and
//! processor Rust compiled it for, so that the line the app prints shows
//! Cargo built it for the phone. It defines ruby_abi_version, as every
//! extension for a development build of Ruby must (build.rs).

#![allow(non_snake_case)]

use std::ffi::{c_char, c_int, c_long};
use std::mem::transmute;
use std::ptr;

type VALUE = usize;
type ID = usize;

extern "C" {
    fn rb_define_module(name: *const c_char) -> VALUE;
    fn rb_define_singleton_method(object: VALUE, name: *const c_char, function: unsafe extern "C" fn() -> VALUE, arity: c_int);
    fn rb_intern(name: *const c_char) -> ID;
    fn rb_funcallv(receiver: VALUE, method: ID, argc: c_int, argv: *const VALUE) -> VALUE;
    fn rb_ary_entry(array: VALUE, offset: c_long) -> VALUE;
    fn rb_num2long(number: VALUE) -> c_long;
    fn rb_int2inum(number: isize) -> VALUE;
    fn rb_utf8_str_new(text: *const c_char, length: c_long) -> VALUE;
}

/// The sum of the Integers in `numbers`, an Array.
unsafe extern "C" fn sum(_module: VALUE, numbers: VALUE) -> VALUE {
    let size = rb_num2long(rb_funcallv(numbers, rb_intern(c"size".as_ptr()), 0, ptr::null()));
    let total: c_long = (0..size).map(|index| rb_num2long(rb_ary_entry(numbers, index))).sum();
    rb_int2inum(total as isize)
}

/// The system and processor Rust compiled this for.
unsafe extern "C" fn built_for(_module: VALUE) -> VALUE {
    let text = format!("{} on {}", std::env::consts::OS, std::env::consts::ARCH);
    rb_utf8_str_new(text.as_ptr().cast(), text.len() as c_long)
}

/// The ABI version of the development build of Ruby this was built for,
/// which that Ruby checks before it loads the extension.
#[cfg(ruby_abi_version)]
#[no_mangle]
pub extern "C" fn ruby_abi_version() -> u64 {
    include!(concat!(env!("OUT_DIR"), "/abi.rs"))
}

#[no_mangle]
pub extern "C" fn Init_rusty() {
    unsafe {
        let rusty = rb_define_module(c"Rusty".as_ptr());
        let sum = transmute::<unsafe extern "C" fn(VALUE, VALUE) -> VALUE, unsafe extern "C" fn() -> VALUE>(sum);
        let built_for = transmute::<unsafe extern "C" fn(VALUE) -> VALUE, unsafe extern "C" fn() -> VALUE>(built_for);
        rb_define_singleton_method(rusty, c"sum".as_ptr(), sum, 1);
        rb_define_singleton_method(rusty, c"built_for".as_ptr(), built_for, 0);
    }
}
