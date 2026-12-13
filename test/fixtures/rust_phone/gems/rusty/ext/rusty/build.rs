// SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
// SPDX-License-Identifier: MIT-0

//! Reads what Ruby's headers would tell the extension, as rb-sys's build
//! does.
//!
//! The ABI version of a development build of Ruby, the number after the
//! + of its ruby_version (RBCONFIG_ruby_version), which such a Ruby asks
//! an extension's ruby_abi_version for before it loads it
//! (include/ruby/internal/abi.h): ruby_abi_version is set, and
//! OUT_DIR/abi.rs holds the number.

use std::{env, fs, path::Path};

fn main() {
    println!("cargo::rerun-if-env-changed=RBCONFIG_ruby_version");
    println!("cargo::rustc-check-cfg=cfg(ruby_abi_version)");

    let version = env::var("RBCONFIG_ruby_version").unwrap_or_default();
    if let Some(abi) = version.split_once('+').and_then(|(_, abi)| abi.parse::<u64>().ok()) {
        println!("cargo::rustc-cfg=ruby_abi_version");
        let out = env::var("OUT_DIR").expect("Cargo sets OUT_DIR");
        fs::write(Path::new(&out).join("abi.rs"), format!("{abi}")).expect("OUT_DIR is writable");
    }
}
