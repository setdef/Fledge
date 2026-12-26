# frozen_string_literal: true

require "fileutils"
require "yaml"
require_relative "../lib/fledge/ruby_choice"
require_relative "../lib/fledge/runtime_join"
require_relative "../lib/fledge/runtimes"
require_relative "download_cache"

# The releases of Outfit's rubies that this Fledge's kits were not tested
# with, on which CI builds apps as a project that chooses another release
# does (.config/ci-pins.yml, chosen-rubies).
#
#   ruby tasks/chosen_rubies.rb FOLDER
#
# puts into FOLDER, a folder of kits for FLEDGE_RUNTIME_DIR, the archives
# that each kit there is joined with for those choices, where a pin has them.
# From the day the kits move to another line of Ruby until the pins do, there
# are none: it says so, on GitHub Actions as a warning of the run's, and
# nothing fails, since no person is in the path of a new line of Ruby to a
# release of Fledge (issue 297).
module ChosenRubies
  PINS = File.expand_path("../.config/ci-pins.yml", __dir__)

  # The name of an archive of Outfit's: the line of its Ruby, such as 4.1,
  # and what follows its version, such as .x86_64_linux.tar.gz.
  ARCHIVE = /\Aruby-(?<line>\d+\.\d+)\.[^.]+(?<use>\..+)\z/

  # A pinned release: the +choice+ that a project would write in fledge.kdl,
  # and its +archives+, each a SHA-256 by the archive's name.
  Release = Data.define(:choice, :archives) do
    # The archive for the use that the one named +tested+ is for, such as
    # x86_64_linux, or nil where the pin has none.
    def beside(tested)
      archives.keys.find { |name| name.end_with?(tested[ARCHIVE, :use]) }
    end

    # Why no kit tested with the archive +tested+ runs this release's
    # rubies, or nil when they are of one line of Ruby.
    def misfit(tested)
      line = archives.keys.first[ARCHIVE, :line]
      return if line == tested[ARCHIVE, :line]

      "No app is checked on a ruby that its project chose: chosen-rubies in .config/ci-pins.yml has #{choice}, Ruby #{line}, " \
        "and the runtimes are Ruby #{tested[ARCHIVE, :line]}. Pin two releases of outfit-rb/builds that are Ruby #{tested[ARCHIVE, :line]} there."
    end
  end

  # Each pinned release, by the name of its pin.
  def self.releases
    YAML.safe_load_file(PINS).fetch("chosen-rubies").transform_values do |pin|
      Release.new(choice: Fledge::RubyChoice.new(repository: pin.fetch("repository"), release: pin.fetch("version")), archives: pin.fetch("archives"))
    end
  end

  def self.keep(folder, downloads: DownloadCache.new, out: $stdout)
    kits = Dir.glob("fledge-kit-*#{Fledge::Runtimes::EXTENSION}", base: folder).sort.map { |name| Fledge::RuntimeJoin::Kit.read(File.join(folder, name)).name }
    releases.each_value do |release|
      misfit = kits.filter_map { |kit| release.misfit(kit) }.first
      next out.puts("::warning title=Nothing checks a chosen ruby::#{misfit}") if misfit

      into = File.join(folder, release.choice.folder)
      kits.filter_map { |kit| release.beside(kit) }.uniq.each do |name|
        FileUtils.mkdir_p(into)
        FileUtils.cp(downloads.fetch("#{release.choice.url}/#{name}", release.archives.fetch(name)), into)
      end
    end
  end

  # Writes each release's SHA256SUMS, as far as its pin has it, into the
  # cache of every program's caches +home+, where fledge build looks for it
  # before it asks GitHub: a check reaches no server.
  def self.write_sums(home)
    releases.each_value do |release|
      folder = File.join(Fledge::Runtimes.new(cache_home: home).cache, release.choice.folder)
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, Fledge::Runtimes::SUMS), release.archives.map { |name, sha256| "#{sha256}  #{name}\n" }.join)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  folder = ARGV.first or abort "usage: ruby tasks/chosen_rubies.rb FOLDER"
  ChosenRubies.keep(folder)
end
