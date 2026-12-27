# frozen_string_literal: true

require "bundled_gems"
require_relative "test_helper"
require "yaml"
require_relative "../tasks/fledge_app"
require_relative "../tasks/winget_folder"

# The project Fledge is built from as a Fledge app (tasks/fledge_app.rb):
# the gem's files, the gemspec, Gemfile, and Gemfile.lock, and a
# fledge.kdl whose name is the command's and which asks for the app's gem.
# test/integration/fledge_app_test.rb builds it.
class FledgeAppTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_the_project_contains_the_gems_files_and_what_bundler_reads_for_them
    Dir.mktmpdir do |dir|
      project = FledgeApp.stage(root: ROOT, to: File.join(dir, "fledge"))

      staged = Dir.glob("**/*", File::FNM_DOTMATCH, base: project).reject { |path| File.directory?(File.join(project, path)) }
      expected = Gem::Specification.load(File.join(ROOT, "fledge.gemspec")).files + %w[fledge.gemspec Gemfile Gemfile.lock fledge.kdl]
      assert_equal expected.sort, staged.sort
      assert_equal File.binread(File.join(ROOT, "lib", "fledge.rb")), File.binread(File.join(project, "lib", "fledge.rb"))
    end
  end

  def test_the_project_contains_none_of_the_checkout_the_gem_leaves_out
    files = FledgeApp.files(ROOT)

    assert_includes files, "exe/fledge"
    assert_empty files.grep(%r{\A(test|examples|tasks|runtime)/})
    assert_equal %w[docs/reference/fledge.usage.kdl], files.grep(%r{\Adocs/}), "the one page fledge reads when it runs"
  end

  def test_the_archive_is_named_for_the_command_and_the_platform
    linux = Fledge::Platform.find("x86_64-linux-musl")
    windows = Fledge::Platform.find("aarch64-mingw-ucrt")

    assert_equal %w[fledge-x86_64-linux-musl.tar.gz fledge-aarch64-mingw-ucrt.zip], [FledgeApp.archive(linux), FledgeApp.archive(windows)]
  end

  def test_the_app_is_named_for_the_command_and_its_build_writes_the_gem_named_fledge
    Dir.mktmpdir do |dir|
      config = Fledge::Config.load(FledgeApp.stage(root: ROOT, to: dir))

      assert_equal ["fledge", "fledge"], [config.name, config.packages&.rubygems]
    end
  end

  # RubyGems.org shows these on the gem's page.
  def test_the_gem_says_what_fledge_does_its_license_and_where_its_source_changelog_and_documentation_are
    Dir.mktmpdir do |dir|
      identity = Fledge::App.at(FledgeApp.stage(root: ROOT, to: dir)).identity

      assert_equal ["Ship a Ruby app to people who don't use Ruby.", "MIT", "https://fledge.setdef.com/docs/"],
        [identity.description, identity.license, identity.homepage]
      assert_equal ["https://github.com/setdef/Fledge", "https://github.com/setdef/Fledge/blob/trunk/CHANGELOG.md"],
        [identity.links.source, identity.links.changelog]
    end
  end

  def test_the_gem_is_named_as_fledge_build_names_it
    platforms = %w[x86_64-linux aarch64-linux-musl arm64-darwin x64-mingw-ucrt].map { |name| Fledge::Platform.find(name) }

    names = platforms.map { |platform| FledgeApp.gem_file(platform, version: "1.2.3") }
    assert_equal "fledge-1.2.3.gem", FledgeApp.no_build_gem_file(version: "1.2.3")
    expected = %w[x86_64-linux-gnu aarch64-linux-musl arm64-darwin x64-mingw-ucrt].map { |platform| "fledge-1.2.3-#{platform}.gem" }

    assert_equal expected, names
  end

  # The staged lockfile is Bundler's, written again because three gems come
  # from folders, so nothing but this says that the app has the gems that
  # the checkout's was tested with.
  def test_the_app_locks_the_gems_and_versions_that_the_checkout_does
    with_gems_by_path do |project|
      ours, theirs = [ROOT, project].map { |root| Bundler::LockfileParser.new(File.read(File.join(root, "Gemfile.lock"))) }

      assert_equal ours.specs.map(&:full_name).sort, theirs.specs.map(&:full_name).sort
      assert_equal ours.platforms.map(&:to_s).sort, theirs.platforms.map(&:to_s).sort
      by_path = theirs.specs.select { |spec| spec.source.instance_of?(Bundler::Source::Path) && spec.name != "fledge" }
      assert_equal GemsByPath::FOLDERS.keys, by_path.map(&:name).sort
    end
  end

  # The gems Ferro's need a newer rb_sys than the lockfile locks here, so
  # Bundler locks another.
  def test_a_lockfile_that_would_lock_another_version_is_refused
    Dir.mktmpdir do |dir|
      project = FledgeApp.stage(root: ROOT, to: File.join(dir, "fledge"))
      lock = File.join(project, "Gemfile.lock")
      File.write(lock, File.read(lock).gsub(/^    rb_sys \([\d.]+\)$/, "    rb_sys (0.9.100)"))

      error = assert_raises(GemsByPath::Moved) { GemsByPath.new(gems).take(project, into: File.join(dir, "gems")) }

      assert_includes error.message, "gone: rb_sys-0.9.100; new: rb_sys-"
    end
  end

  # Fledge compiles the gems from the copies, and ships them, so a copy has
  # each file that the gem's package has, its licenses among them, and
  # nothing that Bundler compiled for this computer's Ruby.
  def test_the_folder_of_a_gem_has_what_its_package_has
    with_gems_by_path do |project, folders|
      gems.select { |gem| GemsByPath::FOLDERS.key?(gem.name) }.each do |gem|
        copy = File.join(folders, GemsByPath::FOLDERS.fetch(gem.name))
        copied = files(copy)

        assert_equal (GemsByPath.files(gem) | ["#{gem.name}.gemspec"]).sort, copied.sort
        refute_empty copied.grep(/\ALICENSE/)
        assert_empty copied.grep(/\.(?:so|bundle)\z/)
        assert_equal gem.extensions, Gem::Specification.load(File.join(copy, "#{gem.name}.gemspec")).extensions
      end
      assert_path_exists File.join(project, "Gemfile.lock")
    end
  end

  # The paths that a move of a gem, or a new file of Fledge's, would give
  # the app for ARM64 Windows, whose name is the longest. A run for trunk
  # builds that app only before a release, and this says so on every push.
  def test_no_file_of_fledges_or_of_its_gems_has_a_path_too_long_for_winget
    api = File.basename(Gem.default_dir)
    installed, by_path = gems.reject { |gem| %w[bundler fledge].include?(gem.name) }.partition { |gem| !GemsByPath::FOLDERS.key?(gem.name) }
    paths = FledgeApp.files(ROOT).map { |path| "app/#{path}" }
    paths.concat(installed.flat_map { |gem| under("ruby/lib/ruby/gems/#{api}/gems/#{gem.full_name}", GemsByPath.files(gem)) })
    paths.concat(installed.flat_map { |gem| under("ruby/lib/ruby/gems/#{api}/extensions/aarch64-mingw-ucrt/#{api}/#{gem.full_name}", compiled(gem)) })
    paths.concat(by_path.flat_map { |gem| under("app/vendor/cache/#{GemsByPath::FOLDERS.fetch(gem.name)}", GemsByPath.files(gem) + under("lib", compiled(gem))) })

    assert_operator paths.size, :>, 1000
    assert_empty WingetFolder.too_long(under("fledge-aarch64-mingw-ucrt", paths))
  end

  # The Ruby that mise.toml pins is from the release of Outfit's that the
  # runtimes have, and moves with them, so the pin watch, which runs the unit
  # tests on a move before it pushes one, learns here that the move would
  # bring a path too long. ReleaseFiles reads the Windows runtimes' paths.
  def test_no_file_of_the_ruby_has_a_path_too_long_for_winget
    api = File.basename(Gem.default_dir)
    bundled = Dir.children(File.join(Gem.default_dir, "gems")).select { |name| Gem::BUNDLED_GEMS::SINCE.key?(name[/\A(.+)-[^-]+\z/, 1]) }
    gems = bundled.flat_map { |name| under("ruby/lib/ruby/gems/#{api}/gems/#{name}", files(File.join(Gem.default_dir, "gems", name))) }
    library = under("ruby/lib/ruby/#{api}", files(RbConfig::CONFIG.fetch("rubylibdir")))

    refute_empty gems.grep(%r{/rdoc-})
    assert_operator library.size, :>, 500
    assert_empty WingetFolder.too_long(under("fledge-aarch64-mingw-ucrt", gems + library))
  end

  def test_wingets_folder_is_the_one_of_the_package_that_cutter_proposes
    assert_equal WingetFolder::PACKAGE, YAML.safe_load_file(File.join(ROOT, ".config", "cutter.yml")).dig("winget", "package")
    assert_equal 137, WingetFolder::ROOM
    assert_equal ["a" * 138], WingetFolder.too_long(["a" * 137, "a" * 138])
  end

  # The specifications of the app's gems, as Bundler installed them.
  private def gems = Bundler.definition.specs_for([:default])

  # The paths of the files in +folder+.
  private def files(folder) = Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| File.file?(File.join(folder, path)) }

  private def under(folder, paths) = paths.map { |path| "#{folder}/#{path}" }

  # The files Bundler has in the gem's extensions folder.
  private def compiled(gem)
    files(gem.extension_dir).reject { |path| path.include?(".dSYM/") }
  end

  # Yields the project staged as the app's build stages it, and the folder
  # of its gems beside it.
  private def with_gems_by_path
    Dir.mktmpdir do |dir|
      project = FledgeApp.stage(root: ROOT, to: File.join(dir, "fledge"))
      GemsByPath.new(gems).take(project, into: File.join(dir, "gems"))
      yield project, File.join(dir, "gems")
    end
  end
end
