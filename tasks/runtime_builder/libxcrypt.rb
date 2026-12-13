# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "etc"
require "fileutils"
require_relative "glibc_runtime"

class RuntimeBuilder
  # libxcrypt, which the Ruby archive's bin/ruby links dynamically
  # (RubyArchive), built from runtime/sources.yml's pin.
  module Libxcrypt
    # libxcrypt's configure options: those of rv-ruby's
    # rv-portable-libxcrypt formula, shared instead of static, and with
    # libxcrypt's own --disable-werror, which drops only the -Werror its
    # configure adds and keeps every warning it enables. libxcrypt 4.5.2
    # does not build otherwise where GCC defaults to C23 (GCC 15) and
    # glibc's strchr keeps its argument's const (glibc 2.43): its
    # crypt-sm3-yescrypt.c and crypt-gost-yescrypt.c assign that result
    # to a char *, which libxcrypt fixed after 4.5.2, in commit
    # 174c24d6e8. The LGPL source bundle
    # (tasks/license_audit/source_bundle.rb) prints these options as the
    # way the archive's copy was built.
    CONFIGURE = %w[
      --enable-shared
      --disable-static
      --disable-obsolete-api
      --disable-xcrypt-compat-files
      --disable-failure-tokens
      --disable-valgrind
      --disable-werror
    ].freeze

    # The name libcrypt gives itself.
    LIBRARY = /\Alibcrypt\.so\.\d+\z/

    # The shared libraries a program linked against it may need: glibc's,
    # and this one.
    ALLOWED = Regexp.union(GlibcRuntime::SYSTEM, LIBRARY)

    # Builds libxcrypt from its pin, shared, with CONFIGURE, into a prefix
    # in +build_dir+, and returns the prefix.
    def self.build(builder, build_dir)
      pin = builder.sources.fetch("libxcrypt")
      tarball = builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      source = File.join(build_dir, "libxcrypt")
      prefix = File.join(build_dir, "libxcrypt-prefix")
      FileUtils.mkdir_p(source)
      # The build owns what it unpacks, whoever owned it in the archive:
      # as root in a container, tar otherwise keeps the archive's owners,
      # which a user namespace cannot map.
      builder.run("tar", "-xJf", tarball, "-C", source, "--strip-components=1", "--no-same-owner")
      builder.run("./configure", "--prefix=#{prefix}", *CONFIGURE, chdir: source)
      builder.run("make", "-j#{Etc.nprocessors}", chdir: source)
      builder.run("make", "install", chdir: source)
      prefix
    end
  end
end
