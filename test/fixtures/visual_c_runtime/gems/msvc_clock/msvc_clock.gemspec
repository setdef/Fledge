# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# A gem whose C extension imports MSVCP140.dll, Microsoft's C++ runtime,
# as a gem's DLL built with Visual Studio imports it, compiled with
# MSYS2's toolchain against an import library that dlltool writes from
# msvcp140.def. For test/integration/built_app_test.rb.
Gem::Specification.new do |spec|
  spec.name = "msvc_clock"
  spec.version = "1.0.0"
  spec.authors = ["Kerrick Long"]
  spec.summary = "A C extension that imports Microsoft's C++ runtime, for test/integration/built_app_test.rb"
  spec.license = "MIT-0"
  spec.files = [
    "ext/msvc_clock/extconf.rb",
    "ext/msvc_clock/msvc_clock.c",
    "ext/msvc_clock/msvcp140.def",
  ]
  spec.extensions = ["ext/msvc_clock/extconf.rb"]
end
