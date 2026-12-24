# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "mobile"

class RuntimeBuilder
  # iOS and iPadOS: Outfit's ruby for devices and for the Simulator, both
  # arm64 (ADR 110), whole and as its release publishes it, and beside it
  # Fledge's own C, as source, which an app's Xcode project compiles with
  # it into the framework FledgeRuby.
  #
  # Outfit's files keep their paths: OutfittedRuby.xcframework, whose each
  # slice holds OutfittedRuby.framework (Ruby's library, which each of its
  # extensions links, and Ruby's headers), the Ruby the slice runs, its
  # lib/ruby, with each of Ruby's extensions, encodings, and bundled gems'
  # extensions a dynamic library at its path there, as on a desktop;
  # outfit.links, which names each one's framework in an app; the privacy
  # manifests of the libraries they link (privacy); Ruby's headers in
  # include/, which mkmf looks for as on a desktop; and its CA certificates
  # in libexec/, which an app copies into its bundle for the slice it
  # builds. SOURCE holds the embedding API (runtime/mobile/) with its
  # header, module map, and the list of the names it exports. The build
  # compiles it against each slice, so that a runtime's C is known to
  # compile with the runtime's ruby, though nothing compiled here ships.
  class IOS < Recipe
    # The framework an app's project compiles SOURCE into.
    FRAMEWORK = "FledgeRuby"

    # The folder of the runtime that holds Fledge's C, as source, which an
    # app's Xcode project compiles into FRAMEWORK: the sources, so that
    # they match the runtime they were tested with, and the license audit
    # accounts for them.
    SOURCE = FRAMEWORK

    # Outfit's framework and XCFramework, which the runtime keeps as
    # released.
    OUTFIT_FRAMEWORK = "OutfittedRuby"
    OUTFIT_XCFRAMEWORK = "#{OUTFIT_FRAMEWORK}.xcframework"

    # The module map of FledgeRuby.framework: a framework's module names
    # no libraries to link, since its binary's own load commands do. It
    # exports the embedding API's header alone, so a host that calls
    # Ruby's C API imports OutfittedRuby's headers itself.
    MODULE_MAP = File.join(Mobile::MOBILE, "ios", "module.modulemap")

    # The names the framework's binary exports (fledge_ruby.h), in the list
    # the linker reads, which says why.
    EXPORTS = File.join(Mobile::MOBILE, "ios", "exports.txt")

    # Every file of SOURCE: the embedding API and the system log it writes
    # to, the parts of the launcher it shares, their headers, the module
    # map, and EXPORTS.
    SOURCES = [
      *%w[fledge_ruby.c fledge_ruby.h output.c apple.c mobile.h].map { |name| File.join(Mobile::MOBILE, name) },
      *%w[config.c bundler.c launcher.h].map { |name| File.join(Recipe::LAUNCHER, name) },
      MODULE_MAP,
      EXPORTS,
    ].freeze

    def hosts
      @builder.platform.hosts
    end

    def build(stage)
      OutfitArchive.new(@builder).unpack(stage, library: File.join(OUTFIT_XCFRAMEWORK, "*", "lib", "ruby"))
      sources(stage)
      @builder.platform.targets.each { |target| check_sources(target, stage) }
    end

    # Copies Fledge's C (SOURCES) into SOURCE under +stage+, flat, since
    # the files include each other by name.
    def sources(stage)
      folder = File.join(stage, SOURCE)
      FileUtils.mkdir_p(folder)
      FileUtils.cp(SOURCES, folder)
    end

    # Compiles SOURCE's C for +target+ against the headers of Outfit's
    # framework in the same slice of +stage+, with the launcher's warnings
    # as errors and under clang's static analyzer.
    private def check_sources(target, stage)
      folder = File.join(@build_dir, target.name)
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      source = File.join(stage, SOURCE)
      cc = compiler(target).split
      flags = [
        "-std=gnu11",
        "-Os",
        *WARNINGS,
        "-isystem",
        File.join(stage, OUTFIT_XCFRAMEWORK, target.slice, "#{OUTFIT_FRAMEWORK}.framework", "Headers"),
        "-I",
        source,
      ]
      Dir.glob("*.c", base: source).sort.each do |name|
        file = File.join(source, name)
        @builder.run(*cc, "--analyze", "-Xclang", "-analyzer-werror", *flags, file, "-o", File.join(folder, "analysis.plist"))
        @builder.run(*cc, *flags, "-c", file, "-o", File.join(folder, "#{File.basename(name, '.c')}.o"))
      end
    end

    private def sysroot(target)
      (@sysroots ||= {})[target.sdk] ||= @builder.capture("xcrun", "--sdk", target.sdk, "--show-sdk-path").strip
    end

    private def compiler(target)
      "#{@builder.capture('xcrun', '--sdk', target.sdk, '--find', 'clang').strip} -target #{target.triple} -isysroot #{sysroot(target)}"
    end
  end
end
