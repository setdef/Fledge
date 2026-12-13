# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "etc"
require "fileutils"
require "rbconfig"

class RuntimeBuilder
  # Builds CRuby from its pinned release-shaped tarball into a prefix of
  # its own, as rv-ruby builds its portable Rubies: a static libruby that
  # finds its library from the program that holds it, YJIT, every
  # extension a shared object, and OpenSSL, libyaml, libffi, and zlib
  # built from their pins and linked statically into the extensions that
  # use them, with Mozilla's CA certificates as libexec/cert.pem, found
  # as the computer's own programs find them (SystemCertificates).
  # RubyArchive builds the Ruby that Fledge publishes for macOS and glibc
  # Linux with it.
  #
  # Ruby is built in its source folder, as rv-ruby builds it
  # (Abstract/rv-ruby.rb, lines 157 to 174, at spinel-coop/rv-ruby
  # f57186e): tool/rbinstall.rb writes each default gem's specification
  # from its gemspec in the folder make runs in, and built beside its
  # source, io-nonblock's specification keeps RubyGems from activating
  # the gem for require "io/nonblock".
  class RubyBuild
    # Ruby's gems/bundled_gems may name a commit for a bundled gem (debug,
    # irb, and prism in 4.1.0-preview1; debug at master 9edafa91ca), and
    # where the build machine has git, extract-gems clones each from
    # GitHub and builds its gem from that commit (common.mk, lines 1573 to
    # 1589 at 4.1.0-preview1) in place of the one the tarball carries in
    # gems/. Without git (configure.ac, lines 138 to 156) the build takes
    # the tarball's, which its SHA-256 pins, and downloads nothing.
    NO_GIT = "--without-git"

    # Every library is position-independent, since it goes into a program
    # or a shared object.
    PIC = ["-fPIC"].freeze

    # OpenSSL's folder is /etc/ssl, as a Unix computer's own OpenSSL has
    # it.
    OPENSSL_OPTIONS = [*PIC, "--openssldir=/etc/ssl"].freeze

    # +pins+ holds the pins of ruby, openssl, libyaml, libffi, zlib, and
    # ca-certificates; +openssl_target+ is OpenSSL's Configure target;
    # +options+ are configure options beyond the common ones, and +ldflags+
    # the LDFLAGS Ruby links with, or +nil+ for none (macOS). A
    # +library_path+ names a prefix of other libraries Ruby's configure may
    # find (libxcrypt's, on glibc Linux), and +env+ sets variables of every
    # step's environment (the Rust compiler's PATH, say).
    def initialize(builder:, build_dir:, pins:, openssl_target:, options: [], ldflags: "-static-libgcc", library_path: nil, env: {})
      @builder = builder
      @build_dir = build_dir
      @pins = pins
      @openssl_target = openssl_target
      @options = options
      @ldflags = ldflags
      @library_path = library_path
      @env = env
    end

    # Builds the libraries and Ruby, installs Ruby into +prefix+, and
    # returns it.
    def call(prefix = File.join(@build_dir, "prefix"))
      deps = File.join(@build_dir, "deps")
      %w[zlib libyaml libffi].each { |name| build_autotools(name, deps) }
      build_openssl(deps)
      FileUtils.rm_rf(prefix)
      source = unpack(@pins.fetch("ruby"), "ruby")
      env = ruby_environment(deps)
      logged("ruby-configure", "./configure", *configure_options(prefix, deps), chdir: source, env:)
      logged("ruby-make", "make", "-j#{Etc.nprocessors}", chdir: source, env:)
      logged("ruby-install", "make", "install-nodoc", chdir: source, env:)
      ca = @pins.fetch("ca-certificates")
      bundle = File.join(prefix, "libexec", "cert.pem")
      FileUtils.mkdir_p(File.dirname(bundle))
      FileUtils.cp(@builder.fetch(ca.fetch("url"), ca.fetch("sha256")), bundle)
      SystemCertificates.edit_ruby(File.join(prefix, "lib", "ruby"))
      prefix
    end

    # With NO_GIT, the build takes the bundled gems the pinned
    # tarball carries in gems/, and downloads none.
    def configure_options(prefix, deps)
      [
        NO_GIT,
        "--prefix=#{prefix}",
        "--enable-load-relative",
        "--disable-shared",
        "--enable-yjit",
        "--with-baseruby=#{RbConfig.ruby}",
        "--with-out-ext=win32,win32ole",
        *@options,
        "--disable-install-doc",
        "--disable-install-rdoc",
        "--with-openssl-dir=#{deps}",
        "--with-libyaml-dir=#{deps}",
        "--with-libffi-dir=#{deps}",
        "--with-zlib-dir=#{deps}",
        "--without-gmp",
        *(@library_path ? ["CPPFLAGS=-I#{File.join(@library_path, 'include')}"] : []),
        *ldflags_option,
      ]
    end

    # What Ruby's configure and make run with beyond the build's own
    # variables: PKG_CONFIG_PATH naming only the libraries built for it,
    # so that an extension whose extconf.rb asks pkg-config, as psych's
    # does for libyaml, finds those and never what the Ruby running the
    # build put there (jdx/ruby's rbconfig.rb puts its own prefix's
    # lib/pkgconfig first in PKG_CONFIG_PATH, which every program it
    # starts inherits).
    def ruby_environment(deps)
      { "PKG_CONFIG_PATH" => File.join(deps, "lib", "pkgconfig") }
    end

    # LDFLAGS for configure, or none when there is nothing to pass, as on
    # macOS, whose clang refuses -static-libgcc.
    private def ldflags_option
      flags = [*(@library_path ? ["-L#{File.join(@library_path, 'lib')}"] : []), *@ldflags].join(" ")
      flags.empty? ? [] : ["LDFLAGS=#{flags}"]
    end

    private def build_autotools(name, prefix)
      source = unpack(@pins.fetch(name), name)
      options = (name == "zlib") ? ["--static"] : ["--disable-shared", "--enable-static", "--with-pic"]
      options += %w[--disable-docs --disable-multi-os-directory] if name == "libffi"
      logged("#{name}-configure", "./configure", "--prefix=#{prefix}", "--libdir=#{File.join(prefix, 'lib')}",
        *options, chdir: source, env: { "CFLAGS" => ["-O2", *PIC].join(" ") })
      logged("#{name}-make", "make", "-j#{Etc.nprocessors}", chdir: source)
      logged("#{name}-install", "make", "install", chdir: source)
    end

    private def build_openssl(prefix)
      source = unpack(@pins.fetch("openssl"), "openssl")
      SystemCertificates.edit_openssl(source)
      logged("openssl-configure", "./Configure", @openssl_target, "no-shared", "no-tests", "no-apps", "no-docs", "no-module",
        *OPENSSL_OPTIONS, "--prefix=#{prefix}", "--libdir=lib", chdir: source)
      logged("openssl-make", "make", "-j#{Etc.nprocessors}", "build_libs", chdir: source)
      logged("openssl-install", "make", "install_dev", chdir: source)
    end

    private def unpack(pin, name)
      tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      folder = File.join(@build_dir, "sources", name)
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      # The build owns what it unpacks: as root of a user namespace (the
      # glibc runtimes' image, entered with bubblewrap), tar otherwise
      # keeps the archive's owners, which the namespace cannot map.
      @builder.run("tar", "-xzf", tarball, "-C", folder, "--strip-components=1", "--no-same-owner", chdir: folder)
      folder
    end

    private def logged(name, *command, chdir:, env: {})
      path = File.join(@build_dir, "logs", "#{name}.log")
      FileUtils.mkdir_p(File.dirname(path))
      @builder.run(@env.merge(env), *command, chdir:, out: path, err: [:child, :out])
    rescue RuntimeError
      warn File.readlines(path).last(150).join
      raise
    end
  end
end
