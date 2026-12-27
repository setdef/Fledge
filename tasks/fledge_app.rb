# frozen_string_literal: true

require "fileutils"
require_relative "../lib/fledge"
require_relative "app_downloads"
require_relative "extension_notices"
require_relative "gem_notices"
require_relative "gems_by_path"

# Fledge built as a Fledge app by this checkout's fledge (issue 513).
#
# The project the app is built from contains the files the gem packages,
# with fledge.gemspec, Gemfile, and Gemfile.lock beside them, so that
# the app's gems are the ones Gemfile.lock locks for the gem, and
# whatever those compile is compiled here, on the runtime's Ruby. The
# project is staged in a folder of its own because fledge build ships a
# project's whole folder, and the checkout's contains the tests, the
# examples, and the documents, which the gem leaves out. The app gets the
# gems of the default group alone, as fledge build gives any app, three of
# them from folders beside the project (tasks/gems_by_path.rb). The
# project also contains the notices of what is compiled into the
# extensions of the app's Rust gems (tasks/extension_notices.rb), which
# the gems' source has none of, and the licenses of the gems whose
# packages hold none (tasks/gem_notices.rb).
#
#   bundle exec ruby tasks/fledge_app.rb OUT
#
# builds the app and its gems into the folder OUT and prints the paths
# fledge build prints, on the runtime fledge build finds (FLEDGE_RUNTIME_DIR, or the
# release of the checkout's version). It runs after bundle install: it
# fetches the crates of the Rust gems, and takes the rest of what the gems
# are made of from what Bundler installed (tasks/app_downloads.rb).
module FledgeApp
  # The project's fledge.kdl: the program is the gemspec's one
  # executable, the app takes the command's name, and the build writes,
  # beside the archive, the gems that RubyGems.org serves (issue 675). The
  # gem's page takes what Fledge does, its license, and where its source
  # and changelog are from fledge.gemspec, and, as its homepage, where the
  # documentation is.
  CONFIG = <<~KDL
    name "fledge"
    homepage "https://fledge.setdef.com/docs/"
    packages {
        rubygems "fledge"
    }
  KDL

  # The files beside the gem's that a build of the gem's project reads.
  PROJECT = %w[fledge.gemspec Gemfile Gemfile.lock].freeze

  # The name fledge build gives the archive of +platform+'s app (a
  # Fledge::Platform), which a release publishes under that name, as
  # setdef's other apps built with Fledge are published.
  def self.archive(platform) = "fledge-#{platform}#{platform.archive_extension}"

  # The name fledge build gives the gem of +platform+'s app (a
  # Fledge::Platform) at +version+, which a release publishes beside the
  # archive.
  def self.gem_file(platform, version: Fledge::VERSION)
    Gem::Specification.new do |spec|
      spec.name = "fledge"
      spec.version = version
      spec.platform = Fledge::Packages::RubyGem.gem_platform(platform)
    end.file_name
  end

  # The name fledge build gives the gem of the app at +version+ for
  # computers that Fledge has no build for, which every platform's build
  # writes and a release publishes once.
  def self.no_build_gem_file(version: Fledge::VERSION)
    Gem::Specification.new("fledge", version).file_name
  end

  # Copies the gem's files of the checkout at +root+, and PROJECT, into
  # the folder +to+, writes the project's fledge.kdl there, and returns
  # +to+.
  def self.stage(root:, to:)
    files(root).each do |file|
      FileUtils.mkdir_p(File.join(to, File.dirname(file)))
      FileUtils.cp(File.join(root, file), File.join(to, file))
    end
    File.write(File.join(to, "fledge.kdl"), CONFIG)
    to
  end

  # The gem's files, as fledge.gemspec lists them, and PROJECT, relative
  # to +root+.
  def self.files(root)
    (Gem::Specification.load(File.join(root, "fledge.gemspec")).files + PROJECT).uniq.sort
  end

  # Writes the notices of what is compiled into the extensions of the
  # app's Rust gems into the staged +project+, from the source of +gems+,
  # those of this process's bundle, which Gemfile.lock locks for the app too,
  # and the licenses of those gems whose packages hold none
  # (tasks/gem_notices.rb).
  def self.write_notices(project, gems:)
    ExtensionNotices.new(gems:, platform: Fledge::Platform.local).write(project)
    GemNotices.write(project, gems:)
  end

  # Stages the project of the checkout at +root+ in the folder +work+,
  # with the gems beside it and the notices, builds it into the folder +out+ with this checkout's fledge, given
  # +env+, and returns fledge build's status, writing its paths to +out_io+
  # and the rest to +err+. git and cargo ask no server meanwhile
  # (AppDownloads#offline).
  def self.build(root:, work:, out:, env: ENV, out_io: $stdout, err: $stderr)
    AppDownloads.of_the_bundle.offline(File.join(work, "repositories")) do
      gems = Bundler.definition.specs_for([:default])
      project = stage(root:, to: File.join(work, "fledge"))
      GemsByPath.new(gems).take(project, into: File.join(work, "gems"))
      write_notices(project, gems:)
      Fledge::CLI::Build.new(out: out_io, err:, env:).call(["--out", out, project])
    end
  end
end

if $PROGRAM_NAME == __FILE__
  out = ARGV.first
  abort "usage: ruby tasks/fledge_app.rb OUT" unless out
  require "tmpdir"
  AppDownloads.of_the_bundle.fetch
  Dir.mktmpdir("fledge-app") do |work|
    exit FledgeApp.build(root: File.expand_path("..", __dir__), work:, out: File.expand_path(out))
  end
end
