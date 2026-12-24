# frozen_string_literal: true

require "tmpdir"
require_relative "compiled_gem"
require_relative "entry"
require_relative "error"
require_relative "gem_wrapper"

module Fledge
  # The executables an app's gems add to its Ruby's bin folder, as
  # <tt>gem install</tt> writes them with the app's RubyGems: a
  # Fledge::GemWrapper for each command a gem lists whose script the gem
  # has, and on Windows a <tt>.bat</tt> file beside it. It runs no Ruby
  # of the app's, so any computer writes them for any platform.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   executables = Fledge::GemExecutables.new(bin_dir: "ruby/bin", windows: true)
  #   executables.entries([Fledge::GemPackage.new("rake-13.3.1.gem")]).map(&:path)
  #   # => ["ruby/bin/rake", "ruby/bin/rake.bat"]
  #--
  # SPDX-SnippetEnd
  #++
  class GemExecutables
    # The executables that go in +bin_dir+, a runtime's bin folder, with
    # a <tt>.bat</tt> file each when +windows+.
    def initialize(bin_dir:, windows:)
      @bin_dir = bin_dir
      @windows = windows
    end

    # The entries for the commands of +packages+ (Fledge::GemPackage,
    # Fledge::GitPackage, Fledge::PathPackage, or Fledge::CompiledGem), in
    # the order the gems are installed in: of two with one command, the
    # later has it. Raises Fledge::Error for a gem RubyGems would refuse.
    def entries(packages)
      files = {} # : Hash[String, String]
      packages.each { |package| files.merge!(files_of(package)) }
      files.map { |name, content| Entry.file("#{@bin_dir}/#{name}", content, mode: 0o755) }
    end

    # The executables of one gem, by file name. Its scripts are read as it
    # comes, before anything compiles it, as RubyGems unpacks it.
    private def files_of(package)
      package = package.package if package.is_a?(CompiledGem)
      spec = package.spec
      files = {} # : Hash[String, String]
      return files if spec.executables.empty?

      Dir.mktmpdir do |work|
        folder = package.on_disk(work)
        spec.executables.map { |program| utf8(program) }.each do |program|
          script = script(folder, spec, program)
          files.merge!(wrapped(GemWrapper.new(gem: spec.name, program:, script:))) if script
        end
      end
      files
    end

    # RubyGems reads the names in a packed gem as BINARY strings, which
    # can't be joined with a path outside ASCII.
    private def utf8(name)
      name.dup.force_encoding(Encoding::UTF_8)
    end

    private def wrapped(wrapper)
      files = { wrapper.program => wrapper.text }
      files["#{wrapper.program}.bat"] = wrapper.batch_file if @windows
      files
    end

    # The bytes of +program+'s script in +folder+, or +nil+ when the gem
    # has none, for which RubyGems writes nothing.
    private def script(folder, spec, program)
      path = Pathname.new(File.join(".", spec.bindir, program)).cleanpath.to_s
      if path.start_with?("../")
        raise Error, "gem #{spec.name}'s executable #{program} is outside the gem, in its bindir #{spec.bindir.inspect}"
      end

      file = File.join(folder, path)
      File.binread(file) if File.file?(file)
    end
  end
end
