// SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
// SPDX-License-Identifier: MIT-0

//! Reads what Ruby's headers would tell the extension, as rb-sys's build
//! does.
//!
//! The width of rb_len_t, as Ruby's headers give it to bindgen, which
//! rb-sys runs to declare Ruby's C API: from the -DSIZEOF_RB_LEN_T=N that
//! BINDGEN_EXTRA_CLANG_ARGS holds, or its name followed by the target,
//! which bindgen reads first. Ruby's rb_len_t is int64_t when N is wider
//! than long, and long otherwise (include/ruby/internal/value.h), so
//! rb_len_t_i64 is set in that case.
//!
//! The ABI version of a development build of Ruby, the number after the
//! + of its ruby_version (RBCONFIG_ruby_version), which such a Ruby asks
//! an extension's ruby_abi_version for before it loads it
//! (include/ruby/internal/abi.h): ruby_abi_version is set, and
//! OUT_DIR/abi.rs holds the number.

use std::{env, fs, path::Path};

fn main() {
    let target = env::var("TARGET").unwrap_or_default().replace('-', "_");
    let names = [format!("BINDGEN_EXTRA_CLANG_ARGS_{target}"), "BINDGEN_EXTRA_CLANG_ARGS".to_string()];
    for name in [names[0].as_str(), names[1].as_str(), "RBCONFIG_ruby_version"] {
        println!("cargo::rerun-if-env-changed={name}");
    }
    println!("cargo::rustc-check-cfg=cfg(rb_len_t_i64)");
    println!("cargo::rustc-check-cfg=cfg(ruby_abi_version)");

    let args = names.iter().find_map(|name| env::var(name).ok()).unwrap_or_default();
    let width = args.split_whitespace().find_map(|arg| arg.strip_prefix("-DSIZEOF_RB_LEN_T=")).and_then(|n| n.parse::<usize>().ok());
    let long = if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") { 4 } else { 8 };
    if width.is_some_and(|width| width > long) {
        println!("cargo::rustc-cfg=rb_len_t_i64");
    }

    let version = env::var("RBCONFIG_ruby_version").unwrap_or_default();
    if let Some(abi) = version.split_once('+').and_then(|(_, abi)| abi.parse::<u64>().ok()) {
        println!("cargo::rustc-cfg=ruby_abi_version");
        let out = env::var("OUT_DIR").expect("Cargo sets OUT_DIR");
        fs::write(Path::new(&out).join("abi.rs"), format!("{abi}")).expect("OUT_DIR is writable");
    }
}
