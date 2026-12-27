# frozen_string_literal: true

require "bundler"
require "fileutils"
require "open3"

# The gems that Fledge's app takes from folders beside its project, though
# the checkout's Gemfile takes them from git or a gem server, because the
# folder that fledge build gives a gem of either kind makes their paths too
# long for WinGet (WingetFolder). It puts a gem from a folder outside the
# project in vendor/cache/FOLDER, which is 45 characters shorter for a gem of
# Ferro's. docs/contributors/design/project-tools.md, "Fledge as an app",
# has the other ways that were weighed.
#
# The folders are copies of what Bundler installed, so each gem is the
# version that Gemfile.lock locks, with every file its package has.
class GemsByPath
  # The staged lockfile can't lock the gems that the checkout's does.
  class Moved < StandardError; end

  # Each gem's folder, which has the same name in the app. The names are
  # short because a folder called rake-compiler-dock would give a file a path
  # as long as WinGet can take.
  FOLDERS = { "ferro-kdl" => "kdl", "ferro-usage_lib" => "usage_lib", "rake-compiler-dock" => "dock" }.freeze

  # Those of +gems+, the app's specifications as Bundler has them.
  def initialize(gems)
    @gems = gems.select { |gem| FOLDERS.key?(gem.name) }
  end

  # Copies the gems into the folder +into+, beside the staged +project+,
  # and has its Gemfile and Gemfile.lock take them from there. Raises Moved
  # when Bundler, which writes the lockfile, locks other gems or versions
  # than before.
  def take(project, into:)
    @gems.each { |gem| copy(gem, File.join(into, FOLDERS.fetch(gem.name))) }
    gemfile = File.join(project, "Gemfile")
    File.write(gemfile, @gems.reduce(File.read(gemfile)) { |text, gem| taking(text, gem.name, Pathname(into).relative_path_from(project)) })
    before = GemsByPath.locked(project)
    relock(gemfile)
    after = GemsByPath.locked(project)
    return if after == before

    raise Moved, "Bundler wrote another lockfile for Fledge's app than the checkout's (gone: #{(before - after).join(', ')}; new: #{(after - before).join(', ')})"
  end

  # The gems that the Gemfile.lock of +project+ locks, each with its version
  # and platform.
  def self.locked(project)
    Bundler::LockfileParser.new(File.read(File.join(project, "Gemfile.lock"))).specs.map(&:full_name).sort
  end

  # The files of +gem+, relative to its folder. A git gem's folder also has
  # what Bundler compiled there, and files of the repository that its
  # gemspec leaves out. The specification of an installed gem lists no
  # files, and its folder has those of its package alone.
  def self.files(gem)
    return gem.files if gem.source.is_a?(Bundler::Source::Git)

    root = gem.full_gem_path
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).select { |path| File.file?(File.join(root, path)) }
  end

  # The gemspec is written out, since the gem's own may ask git for its
  # files, and the copy is in no repository.
  private def copy(gem, folder)
    files = GemsByPath.files(gem)
    files.each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      FileUtils.cp(File.join(gem.full_gem_path, path), File.join(folder, path))
    end
    spec = Gem::Specification.load(gem.loaded_from).dup
    spec.files = files
    File.binwrite(File.join(folder, "#{gem.name}.gemspec"), spec.to_ruby)
  end

  # +text+, a Gemfile, with the gem +name+ from its folder in +folders+, in
  # place of any line that takes it from elsewhere.
  private def taking(text, name, folders)
    "#{text.gsub(/^gem "#{Regexp.escape(name)}",.*\n/, '')}gem \"#{name}\", path: \"#{folders}/#{FOLDERS.fetch(name)}\"\n"
  end

  # Has Bundler write the lockfile beside +gemfile+ again, in a process of
  # its own, since a second definition here would change the specifications
  # that this process's bundle has. It asks no server: every gem is
  # installed. CI freezes lockfiles, and this one is a copy that has to
  # change.
  private def relock(gemfile)
    env = {
      "BUNDLE_GEMFILE" => gemfile,
      "BUNDLE_APP_CONFIG" => Bundler.app_config_path.to_s,
      "BUNDLE_FROZEN" => "false",
      "BUNDLE_LOCKFILE" => nil,
      "RUBYOPT" => nil,
      "RUBYLIB" => nil,
    }
    out, status = Open3.capture2e(env, Gem.ruby, "-S", "bundle", "lock", "--local", chdir: File.dirname(gemfile))
    raise Moved, "Bundler could not lock the gems of Fledge's app:\n#{out}" unless status.success?
  end
end
