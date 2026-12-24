# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require "json"
require "tmpdir"
require_relative "mobile"
require_relative "../../lib/fledge/mobile_project/ios_frameworks"
require_relative "../../lib/fledge/mobile_project/ios_ruby_extensions"

class RuntimeBuilder
  # iOS and iPadOS: Outfit's ruby for devices and for the Simulator, both
  # arm64 (ADR 110), whole and as its release publishes it, and beside it
  # Fledge's own library, FledgeRuby.xcframework, built with Xcode's
  # compilers against Outfit's framework.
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
  # builds. Fledge's XCFramework holds, in each slice, FledgeRuby.framework:
  # the embedding API (runtime/mobile/), linked against OutfittedRuby, with
  # its header and a module map, so Swift imports it as FledgeRuby, and the
  # name of each function a host calls its only export. Beside the slices
  # are the Info.plist that Xcode's build tool writes for the XCFramework
  # of each of Ruby's extensions (INDEXES), which Outfit's release lacks.
  class IOS < Recipe
    # Fledge's framework, its binary, and the install name an app finds it
    # by.
    FRAMEWORK = "FledgeRuby"
    INSTALL_NAME = "@rpath/#{FRAMEWORK}.framework/#{FRAMEWORK}".freeze

    # Fledge's XCFramework.
    XCFRAMEWORK = "#{FRAMEWORK}.xcframework"

    # Outfit's framework and XCFramework, which the runtime keeps as
    # released.
    OUTFIT_FRAMEWORK = Fledge::MobileProject::IOSRubyExtensions::LIBRARY
    OUTFIT_XCFRAMEWORK = "#{OUTFIT_FRAMEWORK}.xcframework"

    # The folder of the runtime that holds Fledge's C, as source, which an
    # app's Xcode project compiles into FRAMEWORK: the sources, so that
    # they match the runtime they were tested with, and the license audit
    # accounts for them.
    SOURCE = FRAMEWORK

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

    # The libraries FledgeRuby.framework may need: the system's, and
    # Outfit's framework.
    SYSTEM = %r{\A(?:/usr/lib/|/System/Library/Frameworks/)}

    def hosts
      @builder.platform.hosts
    end

    def build(stage)
      OutfitArchive.new(@builder).unpack(stage, library: File.join(OUTFIT_XCFRAMEWORK, "*", "lib", "ruby"))
      sources(stage)
      frameworks = @builder.platform.targets.to_h { |target| [target, framework(target, stage)] }
      xcframework = File.join(stage, XCFRAMEWORK)
      @builder.run("xcodebuild", "-create-xcframework", *frameworks.values.flat_map { |folder| ["-framework", folder] },
        "-output", xcframework)
      indexes(stage, xcframework)
    end

    # Copies Fledge's C (SOURCES) into SOURCE under +stage+, flat, since
    # the files include each other by name.
    def sources(stage)
      folder = File.join(stage, SOURCE)
      FileUtils.mkdir_p(folder)
      FileUtils.cp(SOURCES, folder)
    end

    # The Info.plist of each extension's XCFramework, in the runtime's
    # Fledge::MobileProject::IOSRubyExtensions::INDEXES as NAME.plist:
    # what <tt>xcodebuild -create-xcframework</tt> writes for that
    # extension's frameworks, made as fledge ios project makes them. It depends
    # on no app, so the runtime's build starts Xcode's build tool once
    # for each extension, and fledge ios project does not, for each app.
    private def indexes(stage, xcframework)
      extensions = Fledge::MobileProject::IOSRubyExtensions.new(File.join(stage, OUTFIT_XCFRAMEWORK),
        indexes: File.join(xcframework, Fledge::MobileProject::IOSRubyExtensions::INDEXES))
      FileUtils.mkdir_p(extensions.indexes)
      Dir.mktmpdir("fledge-indexes") do |work|
        frameworks = extensions.frameworks
        Fledge::MobileProject::IOSFrameworks.xcframeworks(work,
          frameworks.map { |name, files| Fledge::MobileProject::IOSFrameworks::Framework.new(name, files, extensions.manifests(name), nil) },
          identifier: "org.setdef.fledge", version: bundle_version(stage))
        frameworks.each_key do |name|
          made = File.join(work, Fledge::MobileProject::IOSFrameworks::FOLDER, "#{name}.xcframework")
          FileUtils.cp(File.join(made, "Info.plist"), File.join(extensions.indexes, "#{name}.plist"))
        end
      end
    end

    # FledgeRuby.framework for +target+: the embedding API, linked against
    # Outfit's framework in the same slice of +stage+ under INSTALL_NAME,
    # with its header, module map, and Info.plist. Local symbols are
    # stripped.
    private def framework(target, stage)
      slice = File.join(stage, OUTFIT_XCFRAMEWORK, target.slice)
      folder = File.join(@build_dir, target.name, "package")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      framework = File.join(folder, "#{FRAMEWORK}.framework")
      FileUtils.mkdir_p(File.join(framework, "Modules"))
      binary = File.join(framework, FRAMEWORK)
      objects = compile_api(target, slice, folder, File.join(stage, SOURCE))
      @builder.run(*compiler(target).split, "-dynamiclib", "-install_name", INSTALL_NAME, "-Wl,-headerpad_max_install_names",
        "-Wl,-exported_symbols_list,#{EXPORTS}", *objects, "-F#{slice}", "-framework", OUTFIT_FRAMEWORK, "-o", binary)
      @builder.run("xcrun", "strip", "-x", binary)
      check(binary)
      FileUtils.mkdir_p(File.join(framework, "Headers"))
      FileUtils.cp(File.join(Mobile::MOBILE, "fledge_ruby.h"), File.join(framework, "Headers"))
      FileUtils.cp(MODULE_MAP, File.join(framework, "Modules"))
      info(target, framework, stage)
      framework
    end

    # Fails unless +binary+ needs only the system's libraries and Outfit's
    # framework (otool lists its own install name too), and exports the
    # names EXPORTS lists and no others.
    private def check(binary)
      needed = @builder.capture("xcrun", "otool", "-L", binary).lines.drop(1).map { |line| line.strip.split.first.to_s }
      allowed = [INSTALL_NAME, "@rpath/#{OUTFIT_FRAMEWORK}.framework/#{OUTFIT_FRAMEWORK}"]
      foreign = needed.reject { |library| allowed.include?(library) || library.match?(SYSTEM) }
      raise "#{binary} needs libraries iOS does not provide: #{foreign.join(', ')}" unless foreign.empty?

      exported = @builder.capture("xcrun", "nm", "-g", "-U", "-j", binary).split.sort
      listed = File.readlines(EXPORTS, chomp: true).grep_v(/\A#/).sort
      raise "#{binary} exports #{exported.join(', ')}, not #{listed.join(', ')}" unless exported == listed
    end

    # The framework's Info.plist, with the keys an extension's framework
    # carries (Fledge::MobileProject::IOSFrameworks.info), Fledge's own
    # identifier, and Ruby's version (#bundle_version).
    private def info(target, framework, stage)
      Dir.mktmpdir("fledge-info") do |work|
        json = File.join(work, "Info.json")
        File.write(json, JSON.generate(Fledge::MobileProject::IOSFrameworks.info(FRAMEWORK, identifier: "org.setdef.fledge",
          version: bundle_version(stage), platform: Fledge::MobileProject::IOSFrameworks::PLATFORMS.fetch(target.slice))))
        @builder.run("plutil", "-convert", "xml1", "-o", File.join(framework, "Info.plist"), json)
      end
    end

    # The bundle version of Fledge's framework: the numbers of the version
    # of the Ruby in the runtime, such as 4.1.0 for 4.1.0dev, as
    # CFBundleVersion takes them. Never Fledge's version, which nothing a
    # runtime holds names, so that every release whose runtime is built
    # from the same files publishes it unchanged (issue 300).
    private def bundle_version(stage)
      description = File.read(File.join(stage, Fledge::RuntimeContents::DESCRIPTION))
      description[/\Aruby (\d+(?:\.\d+)*)/, 1] or raise "#{Fledge::RuntimeContents::DESCRIPTION} names no Ruby version: #{description}"
    end

    # Fledge's C in the folder +source+, compiled for +target+ against the
    # headers of Outfit's framework in +slice+, with the launcher's
    # warnings as errors and under clang's static analyzer.
    private def compile_api(target, slice, folder, source)
      cc = compiler(target).split
      flags = [
        "-std=gnu11",
        "-Os",
        *WARNINGS,
        "-isystem",
        File.join(slice, "#{OUTFIT_FRAMEWORK}.framework", "Headers"),
        "-I",
        source,
      ]
      Dir.glob("*.c", base: source).sort.map do |name|
        object = File.join(folder, "#{File.basename(name, '.c')}.o")
        file = File.join(source, name)
        @builder.run(*cc, "--analyze", "-Xclang", "-analyzer-werror", *flags, file, "-o", File.join(folder, "analysis.plist"))
        @builder.run(*cc, *flags, "-c", file, "-o", object)
        object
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
