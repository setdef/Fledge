# frozen_string_literal: true

require "fileutils"
require "yaml"
require_relative "../lib/fledge/runtime_join"
require_relative "../lib/fledge/ruby_choice"
require_relative "../lib/fledge/runtimes"
require_relative "download_cache"

# The rubies of a release of Outfit's that this Fledge's kits were not
# tested with, on which CI builds apps as a project that chooses another
# release does (.config/ci-pins.yml, chosen-ruby).
#
#   ruby tasks/chosen_ruby.rb FOLDER
#
# puts into FOLDER, a folder of kits for FLEDGE_RUNTIME_DIR, the archive
# that each kit there is joined with for that choice, where the pin has one.
module ChosenRubies
  PINS = File.expand_path("../.config/ci-pins.yml", __dir__)

  def self.pin = YAML.safe_load_file(PINS).fetch("chosen-ruby")

  # The choice that a project would write in fledge.kdl.
  def self.choice = Fledge::RubyChoice.new(repository: pin.fetch("repository"), release: pin.fetch("version"))

  # The pinned archives, each its SHA-256 by its name.
  def self.archives = pin.fetch("archives")

  # The pinned archive for the use that the one named +tested+ is for, such
  # as x86_64_linux, or nil.
  def self.beside(tested)
    use = tested[/\Aruby-[^.]+\.\d+\.[^.]+\.(.+)\z/, 1]
    archives.keys.find { |name| name.end_with?(".#{use}") }
  end

  def self.keep(folder, downloads: DownloadCache.new)
    kits = Dir.glob("fledge-kit-*#{Fledge::Runtimes::EXTENSION}", base: folder).sort.map { |name| Fledge::RuntimeJoin::Kit.read(File.join(folder, name)) }
    into = File.join(folder, choice.folder)
    kits.filter_map { |kit| beside(kit.name) }.each do |name|
      FileUtils.mkdir_p(into)
      FileUtils.cp(downloads.fetch("#{choice.url}/#{name}", archives.fetch(name)), into)
    end
  end

  # Writes the release's SHA256SUMS, as far as the pin has it, into the
  # cache of every program's caches +home+, where fledge build looks for it
  # before it asks GitHub: a check reaches no server.
  def self.write_sums(home)
    folder = File.join(Fledge::Runtimes.new(cache_home: home).cache, choice.folder)
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, Fledge::Runtimes::SUMS), archives.map { |name, sha256| "#{sha256}  #{name}\n" }.join)
  end
end

if $PROGRAM_NAME == __FILE__
  folder = ARGV.first or abort "usage: ruby tasks/chosen_ruby.rb FOLDER"
  ChosenRubies.keep(folder)
end
