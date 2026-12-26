# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "../error"
require_relative "foreign_library"
require_relative "linking"
require_relative "rust"

module Fledge
  class MobileExtensions
    # Compiles the extension an <tt>extconf.rb</tt> builds, for one target
    # of a phone: it runs the <tt>extconf.rb</tt> with this computer's
    # Ruby, given the phone's <tt>rbconfig.rb</tt> and SHIM, and then
    # +make+, which links the shared object mkmf makes on a desktop, or,
    # for a gem that depends on rb_sys, the one Cargo makes (Rust::SHIM).
    #
    # Use it from Fledge::MobileExtensions, once for each target and each
    # extension an <tt>extconf.rb</tt> builds.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   build = Fledge::MobileExtensions::ExtconfBuild.new(ruby:, work:, load_path: [], environment: {}, run: runner)
    #   build.call(target, gem, "/work/adder/ext/adder", "extconf.rb", [], rust: false).feature # => "adder/adder"
    #--
    # SPDX-SnippetEnd
    #++
    class ExtconfBuild
      # Creates the builder.
      #
      # [ruby] This computer's runtime's Ruby.
      # [work] A folder of the build's own.
      # [load_path] The folders of the code of the gems the compiled gems
      #             depend on, for each <tt>extconf.rb</tt>'s load path.
      # [environment] The environment every command starts from, with the
      #               developer's toolchain variables removed.
      # [run] What runs a command (Runner).
      def initialize(ruby:, work:, load_path:, environment:, run:)
        @ruby = ruby
        @work = work
        @load_path = load_path
        @environment = environment
        @run = run
        @foreign = {} # : Hash[[String, String], ForeignLibrary]
        @linked = {} # : Hash[[String, String], Array[ForeignLibrary]]
      end

      # The ForeignLibrary of each static library that the extensions of
      # +gem+ built for +target+ link from outside the gem. Each is made
      # once, for every gem that links it.
      def foreign_libraries(target, gem)
        @linked.fetch([target.name, gem.name], []).uniq
      end

      # Compiles the extension the +extconf+ in +folder+ builds for
      # +target+, with the gem's build options +args+, or, when its gem
      # depends on rb_sys (+rust+), with Cargo, and returns its Library
      # with no links yet, whose Init function is its own, as on a
      # desktop. Given +within+, each static library its link takes from
      # outside that folder (Linking.foreign_archives) is linked as its
      # ForeignLibrary instead (#foreign_libraries).
      def call(target, gem, folder, extconf, args, rust:, within: nil)
        env = @environment.merge(target.environment).merge("FLEDGE_REPORT" => report_path(folder))
        what = "compiling #{gem}'s extension #{extconf} for #{target.name}"
        reports = configure(env, target, folder, extconf, args, rust:, what:)
        overrides = substitutions(reports, env, target, folder, within, gem)
        make(env, reports, folder, gem, target, what:, overrides:)
        describe(reports, folder, gem, target, env)
      end

      # The shim's report in +folder+.
      private def report_path(folder)
        File.join(folder, "fledge-report.json")
      end

      # Runs the +extconf+ in +folder+ for +target+ with +env+ and the
      # gem's build options +args+, through SHIM and, for a Rust
      # extension (+rust+), Rust::SHIM, and returns the shim's reports of
      # it, written afresh.
      private def configure(env, target, folder, extconf, args, rust:, what:)
        FileUtils.rm_f(report_path(folder))
        includes = [MobileExtensions.rbconfig_folder(target, @work), *@load_path].flat_map { |path| ["-I", path] }
        shims = rust ? [write("fledge_mobile_mkmf.rb", SHIM), write("fledge_mobile_rb_sys.rb", Rust::SHIM)] : [write("fledge_mobile_mkmf.rb", SHIM)]
        @run.call(env, @ruby, "--disable-gems", *includes, *shims.flat_map { |shim| ["-r", shim] }, extconf, *args, chdir: folder, what:)
        JSON.parse(File.read(report_path(folder)))
      end

      # The variables to give make for the one C extension of +reports+,
      # configured in +folder+ for +target+, whose Makefile, read with
      # +env+, links a static library from outside +within+
      # (Linking.foreign_archives): +LIBS+ and +LOCAL_LIBS+ as make expands
      # them, each such library replaced by its ForeignLibrary, made once
      # for every extension that links it. A variable given to make
      # overrides the Makefile's, and an <tt>extconf.rb</tt> may add to
      # +LOCAL_LIBS+ after mkmf writes it (Linking.local_libs), so the
      # Makefile stays as mkmf and the <tt>extconf.rb</tt> wrote it. None
      # for an extension that links no such library, and none without
      # +within+.
      private def substitutions(reports, env, target, folder, within, gem)
        report = reports.first
        return [] if within.nil? || reports.size != 1 || report["rust"]

        values = %w[LIBS LOCAL_LIBS].to_h { |name| [name, Linking.variable(env, folder, name)] }
        libs = "#{report.fetch('libs')} #{values.fetch('LOCAL_LIBS')}"
        flags = Linking.link_flags(libs, dir: folder)
        libraries = Linking.foreign_archives(flags, within:).to_h do |archive|
          made = @foreign[[target.name, archive]] ||= ForeignLibrary.build(target, archive, flags, gem: gem.name, run: @run, env: @environment,
            into: File.join(@work, "foreign"), cxx: Linking.cxx_runtime?(libs))
          (@linked[[target.name, gem.name]] ||= []) << made
          [archive, made.path]
        end
        return [] if libraries.empty?

        values.map { |name, value| "#{name}=#{Linking.substitute(value, libraries, dir: folder)}" }
      end

      # Runs the Makefile the extconf.rb in +folder+ wrote, whose default
      # goal makes the shared object, or, for rb-sys's, copies the shared
      # library Cargo makes to the extension's file, with
      # RB_SYS_EXTRA_CARGO_ARGS out of make's environment, so that Cargo's
      # arguments are the Makefile's. mkmf's Makefile runs with
      # +overrides+, its variables given on make's command line
      # (#substitutions).
      private def make(env, reports, folder, gem, target, what:, overrides: [])
        return @run.call(env, "make", *overrides, chdir: folder, what:) unless reports.any? { |report| report["rust"] }

        Rust.check(target.environment.fetch("CARGO_BUILD_TARGET"), gem: gem.to_s, env:)
        @run.call(env.merge("RB_SYS_EXTRA_CARGO_ARGS" => nil), "make", chdir: folder, what:)
      end

      # What one extension's build came to, from the shim's +reports+ and
      # the Makefile in +folder+, which make reads with +env+: the Library
      # of its file.
      private def describe(reports, folder, gem, target, env)
        raise Error, "#{gem}'s extconf.rb called create_makefile #{reports.size} times, and Fledge builds one extension for each" if reports.size != 1

        report = reports.first
        library = File.join(folder, report.fetch("library"))
        raise Error, "#{gem}'s #{'Rust ' if report['rust']}extension made no #{File.basename(library)} for #{target.name}" unless File.file?(library)

        libs = report["rust"] ? "" : "#{report.fetch('libs')} #{Linking.local_libs(env, folder)}"
        Library.new(gem: gem.name, feature: report.fetch("feature"), path: library, flags: Linking.link_flags(libs, dir: folder), links: [])
      end

      # Writes +text+ to the file +name+ in the build's folder, and
      # returns its path.
      private def write(name, text)
        path = File.join(@work, name)
        File.write(path, text)
        path
      end
    end
  end
end
