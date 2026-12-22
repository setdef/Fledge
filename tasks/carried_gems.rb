# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "../lib/fledge"

# A fixture's lockfile locks each gem that Ruby carries, bundled or
# default, at the version the Ruby it was written with carries. A move of
# Ruby's pin can change that version, and fledge build would then take
# the locked gem from a gem server, which the tests have none of. So the
# tests and checks that build a fixture build a copy relocked to the
# versions their runtime carries. The committed fixtures stay as they
# are, and a fixture's lockfile is left alone for every gem the runtime
# doesn't carry.
module CarriedGems
  # A gem's lockfile line in a list of specs, which sits four spaces in.
  SPEC = /^    (?<name>[\w.-]+) \((?<version>\d[\w.]*)\)$/

  # A runtime's name for a gem of its own, NAME-VERSION.
  FULL_NAME = /\A(?<name>.+)-(?<version>\d[\w.]*)\z/

  # The project to build for the one at +path+ on the runtime archive
  # +runtime+: +path+ itself, or, when its lockfile locks a gem the
  # runtime carries at another version, a copy of it in the folder
  # +into+, relocked. The copy keeps the folder's name, which names an app
  # whose fledge.kdl doesn't.
  def self.fixture(path, runtime:, into:)
    return path if moved(path, runtime).empty?

    copy = File.join(into, File.basename(path))
    FileUtils.mkdir_p(into)
    FileUtils.rm_rf(copy)
    FileUtils.cp_r(path, copy)
    relock(copy, runtime:)
  end

  # Writes into the project at +project+, a copy of a fixture, the version
  # of each gem its lockfile locks that the runtime archive +runtime+
  # carries at another one, and the SHA-256 of the runtime's cached .gem of
  # it, and the version into its Gemfile where the Gemfile pins it.
  # Returns +project+.
  def self.relock(project, runtime:)
    moved(project, runtime).each do |name, (locked, carried)|
      rewrite(File.join(project, "Gemfile.lock")) { |text| lockfile(text, name, locked, carried) { sha256(runtime, "#{name}-#{carried}") } }
      rewrite(File.join(project, "Gemfile")) { |text| text.sub(/^(\s*gem "#{Regexp.escape(name)}", ")#{Regexp.escape(locked)}(")/, "\\1#{carried}\\2") }
    end
    project
  end

  # The version of each gem the lockfile of the project at +project+
  # locks, by the gem's name; none for a project with no lockfile.
  def self.locked(project)
    lockfile = File.join(project, "Gemfile.lock")
    File.file?(lockfile) ? File.read(lockfile).scan(SPEC).to_h : {}
  end

  # The gems of +project+'s lockfile that +runtime+ carries at another
  # version, each with the version locked and the one carried. With no
  # runtime there is no version to take, and fledge build says what is
  # missing.
  private_class_method def self.moved(project, runtime)
    locked = locked(project)
    return {} if locked.empty? || !File.file?(runtime)

    carried = Fledge::RuntimeContents.read(runtime).gems.to_h { |full_name| FULL_NAME.match(full_name).values_at(:name, :version) }
    locked.filter_map { |name, version| [name, [version, carried[name]]] if carried[name] && carried[name] != version }.to_h
  end

  # +text+, a Gemfile.lock, with +name+ at +carried+ where it was at
  # +locked+: in its specs, its dependencies, and its checksums, whose new
  # SHA-256 the block returns when there is one to write.
  private_class_method def self.lockfile(text, name, locked, carried)
    gem = "#{Regexp.escape(name)} \\("
    text = text.gsub(/^(    #{gem})#{Regexp.escape(locked)}(\))$/, "\\1#{carried}\\2")
      .gsub(/^(  #{gem}= )#{Regexp.escape(locked)}(\))$/, "\\1#{carried}\\2")
    text.gsub(/^(  #{gem})#{Regexp.escape(locked)}(\) sha256=)\h+$/) { "#{Regexp.last_match(1)}#{carried}#{Regexp.last_match(2)}#{yield}" }
  end

  # The SHA-256 of the .gem of +full_name+ that the runtime keeps in its
  # gem cache, as RubyGems installed it.
  private_class_method def self.sha256(runtime, full_name)
    cached = Fledge::Archive.names(runtime).find { |name| name.end_with?("/cache/#{full_name}.gem") }
    raise "#{File.basename(runtime)} keeps no #{full_name}.gem in its gem cache" unless cached

    Digest::SHA256.hexdigest(Fledge::Archive.read(runtime, cached))
  end

  private_class_method def self.rewrite(path)
    File.binwrite(path, yield(File.binread(path)))
  end
end
