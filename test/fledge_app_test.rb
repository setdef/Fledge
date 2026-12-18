# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/fledge_app"

# The project Fledge is built from as a Fledge app (tasks/fledge_app.rb):
# the gem's files, the gemspec, Gemfile, and Gemfile.lock, a fledge.kdl
# whose name is the command's, and Bundler's +without+ setting for the
# development group. test/integration/fledge_app_test.rb builds it.
class FledgeAppTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_the_project_contains_the_gems_files_and_what_bundler_reads_for_them
    Dir.mktmpdir do |dir|
      project = FledgeApp.stage(root: ROOT, to: File.join(dir, "fledge"))

      staged = Dir.glob("**/*", File::FNM_DOTMATCH, base: project).reject { |path| File.directory?(File.join(project, path)) }
      expected = Gem::Specification.load(File.join(ROOT, "fledge.gemspec")).files + %w[fledge.gemspec Gemfile Gemfile.lock fledge.kdl .bundle/config]
      assert_equal expected.sort, staged.sort
      assert_equal File.binread(File.join(ROOT, "lib", "fledge.rb")), File.binread(File.join(project, "lib", "fledge.rb"))
    end
  end

  def test_the_project_contains_none_of_the_checkout_the_gem_leaves_out
    files = FledgeApp.files(ROOT)

    assert_includes files, "exe/fledge"
    assert_empty files.grep(%r{\A(test|examples|docs|tasks|runtime)/})
  end

  def test_a_release_names_each_platforms_app_with_its_version_and_platform
    linux = Fledge::Platform.find("x86_64-linux-musl")
    windows = Fledge::Platform.find("aarch64-mingw-ucrt")

    assert_equal %w[fledge-x86_64-linux-musl.tar.gz fledge-aarch64-mingw-ucrt.zip], [FledgeApp.archive(linux), FledgeApp.archive(windows)]
    assert_equal %w[fledge-1.2.3-x86_64-linux-musl.tar.gz fledge-1.2.3-aarch64-mingw-ucrt.zip],
      [FledgeApp.asset(linux, version: "1.2.3"), FledgeApp.asset(windows, version: "1.2.3")]
  end

  def test_the_app_is_named_for_the_command_and_its_bundle_leaves_development_out
    Dir.mktmpdir do |dir|
      project = FledgeApp.stage(root: ROOT, to: dir)

      assert_equal %(name "fledge"\n), File.read(File.join(project, "fledge.kdl"))
      assert_equal %(---\nBUNDLE_WITHOUT: "development"\n), File.read(File.join(project, ".bundle", "config"))
    end
  end
end
