# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require_relative "../../lib/fledge/runtime_join"

class RuntimeBuilder
  # The kit of a runtime: what the folder a recipe built holds beyond the
  # ruby of Outfit's it unpacked there, and which archive of that ruby it
  # was, so that Fledge::RuntimeJoin makes the runtime of the two. The
  # audit judged the folder, so the kit is read from it, whatever a recipe
  # added or changed, and no list of those files is kept.
  class Kit
    # A kit whose ruby +join+ lays out.
    def initialize(join)
      @join = join
    end

    # Writes to +to+ the kit of the runtime folder +stage+, built on the
    # archive +outfit+, which +pin+ of runtime/sources.yml names, and
    # returns +to+. +loads+ is the path in the runtime of each library of
    # Outfit's that a program of Fledge's loads, by the SPDX identifier the
    # runtime's SBOM gives it (LicenseAudit::Report#loads), by which the
    # kit is fitted to another ruby. Raises when +stage+ lacks a file of
    # Outfit's, which the join would put back.
    def write(stage, outfit:, pin:, to:, loads: {})
      Dir.mktmpdir("kit") do |work|
        ruby = File.join(work, "ruby")
        @join.unpack(outfit, into: ruby)
        kit = File.join(work, File.basename(stage))
        add(stage, ruby, kit)
        File.write(File.join(kit, Fledge::RuntimeJoin::MANIFEST), JSON.generate("outfit" => pin.slice("url", "sha256"), "fit" => { "library" => library(kit), "loads" => loads }))
        FileUtils.mkdir_p(File.dirname(to))
        Fledge::Archive.pack(kit, to:)
      end
    end

    # The name of the folder of the ruby's standard library that the kit
    # puts a file in, Fledge's RubyGems defaults.
    private def library(kit)
      found = paths(kit).filter_map { |path| path[%r{(?:\A|/)lib/ruby/([^/]+)/rubygems/defaults/}, 1] }.uniq
      raise "the kit holds RubyGems defaults for no one Ruby library: #{found.join(', ')}" unless found.size == 1

      found.first
    end

    # Copies into +kit+ each file, folder, and link of +stage+ that the
    # ruby in +ruby+ lacks or holds otherwise.
    private def add(stage, ruby, kit)
      held = paths(stage)
      removed = paths(ruby) - held
      raise "the runtime lacks #{removed.join(', ')} of Outfit's ruby, which a kit can't say" unless removed.empty?

      FileUtils.mkdir_p(kit)
      held.each { |path| copy(File.join(stage, path), File.join(kit, path)) unless same?(File.join(ruby, path), File.join(stage, path)) }
    end

    private def paths(root)
      Dir.glob("**/*", File::FNM_DOTMATCH, base: root).reject { |path| File.basename(path) == "." }.sort
    end

    private def same?(outfit, built)
      return File.symlink?(outfit) && File.readlink(outfit) == File.readlink(built) if File.symlink?(built)
      return false if File.symlink?(outfit)
      return File.directory?(outfit) if File.directory?(built)

      File.file?(outfit) && FileUtils.compare_file(outfit, built)
    end

    private def copy(source, target)
      FileUtils.mkdir_p(File.dirname(target))
      if File.symlink?(source)
        File.symlink(File.readlink(source), target)
      elsif File.directory?(source)
        FileUtils.mkdir_p(target)
      else
        FileUtils.cp(source, target, preserve: true)
      end
    end
  end
end
