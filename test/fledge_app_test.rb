# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/fledge_app"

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
end
