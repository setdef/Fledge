# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "recipe"

class RuntimeBuilder
  # macOS and Linux: the launcher and bin/ruby, compiled against the
  # headers of the Ruby in @prefix, so each builds only on its own
  # platform. A subclass gets its Ruby, links the programs, and names in
  # ruby_file the launcher's source that points ruby_api.h's functions at
  # that Ruby's.
  class Unix < Recipe
    # The launcher and bin/ruby, which Hardening reads.
    def programs(stage)
      [File.join(stage, "launcher"), File.join(stage, "bin", "ruby")]
    end

    # The object files of the launcher and of bin/ruby, one array for
    # each, which Hardening reads: a libruby linked into a program brings
    # a canary and checked calls of its own, so Fledge's code is read
    # before it is linked.
    def objects
      @objects || []
    end

    # Compiles each of +sources+ to an object file for the program
    # +output+, with +flags+ and then the Ruby headers' folders, and
    # returns the object files, which it records for #objects.
    private def compile_objects(cc, output, sources, *flags)
      objects = sources.map do |source|
        object = File.join(@build_dir, "objects", File.basename(output), "#{File.basename(source, '.c')}.o")
        FileUtils.mkdir_p(File.dirname(object))
        @builder.run(cc, "-std=gnu11", "-O2", *WARNINGS, *flags, *includes, "-c", source, "-o", object)
        object
      end
      (@objects ||= []) << objects
      objects
    end

    # Ruby's own main.c, which chooses its locale as the launcher does,
    # and hands an app's own program back to its launcher.
    private def ruby_sources
      %w[ruby_main.c relaunch.c config.c locale.c].map { |file| File.join(LAUNCHER, file) } << File.join(LAUNCHER, os_file)
    end

    private def launcher_sources
      (["unix.c", ruby_file, "scrub.c", "config.c", "bundler.c", "locale.c"] + launcher_os_files).map { |file| File.join(LAUNCHER, file) } <<
        File.join(LAUNCHER, os_file)
    end

    # The files only this system's launcher has, and not its bin/ruby.
    private def launcher_os_files
      []
    end

    # Runs gcc's static analyzer over each of +sources+, with +flags+,
    # warnings as errors, as clang's checks every other platform's launcher.
    private def analyze_with_gcc(cc, sources, *flags)
      sources.each do |source|
        @builder.run(cc, "-fanalyzer", "-Werror", "-std=gnu11", *flags, *includes, "-c", source, "-o", File::NULL)
      end
    end

    private def includes
      headers = Dir.glob(File.join(@prefix, "include", "ruby-*")).first or raise "#{@prefix} has no Ruby headers"
      arch = Dir.glob(File.join(headers, "*")).find { |dir| File.directory?(dir) && File.basename(dir) != "ruby" }
      ["-isystem", arch.to_s, "-isystem", headers, "-I", LAUNCHER]
    end
  end
end
