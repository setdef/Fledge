# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"
require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The runtimes of a platform whose Ruby pin says build: outfit
# (RuntimeBuilder::Outfit), which take Outfit's ruby whole.
class RuntimeBuilderOutfitTest < Minitest::Test
  def test_each_platform_with_a_copyleft_runtime_takes_outfits_default_ruby_and_for_that_runtime_the_opt_in_one
    { "x86_64-linux" => RuntimeBuilder::OutfitLinux, "aarch64-linux" => RuntimeBuilder::OutfitLinux, "x64-mingw-ucrt" => RuntimeBuilder::Windows }.each do |name, recipe|
      pins = YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml")).dig("outfit", "platforms", name)
      platform = Fledge::Platform.find(name)

      assert_equal pins.fetch("default"), RuntimeBuilder.new(platform:).outfit_pin, name
      assert_equal pins.fetch("optin"), RuntimeBuilder.new(platform:, copyleft: true).outfit_pin, name
      assert_equal recipe, RuntimeBuilder.new(platform:).__send__(:recipe_class), name
    end
  end

  def test_arm64_windows_builds_its_own_ruby
    assert_nil RuntimeBuilder.new(platform: Fledge::Platform.find("aarch64-mingw-ucrt")).outfit_pin
  end

  # macOS takes Outfit's default ruby, with a launcher that loads its
  # libruby (RuntimeBuilder::OutfitDarwin).
  def test_arm64_darwin_takes_outfits_default_ruby
    pins = YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml")).dig("outfit", "platforms", "arm64-darwin")
    builder = RuntimeBuilder.new(platform: Fledge::Platform.find("arm64-darwin"))

    assert_equal pins.fetch("default"), builder.outfit_pin
    assert_kind_of RuntimeBuilder::OutfitDarwin, builder.__send__(:recipe_class).allocate
  end

  # The runtime keeps every file of Outfit's as the release has it, and
  # Outfit's notices and SBOM in notices/outfit/, which Fledge's notices
  # name (LicenseAudit::OutfitRuby), and adds Fledge's RubyGems defaults.
  def test_the_runtime_unpacks_outfits_ruby_moves_its_notices_and_adds_rubygems_defaults
    unpacked("x86_64-linux", "x86_64_linux") do |stage|
      assert_equal %w[
        RUBY_DESCRIPTION
        lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb
        lib/ruby/4.1.0+8/set.rb
        notices/outfit/NOTICES.txt
        notices/outfit/sbom.spdx.json
        notices/outfit/sources/example/BUILD.txt
      ], files(stage)
      assert_equal "class Set; end\n", File.read(File.join(stage, "lib/ruby/4.1.0+8/set.rb"))
    end
  end

  # A Windows runtime keeps the ruby in ruby/, beside the launchers, with
  # its notices and its description where every runtime has them.
  def test_a_windows_runtime_unpacks_outfits_ruby_into_its_ruby_folder
    unpacked("x64-mingw-ucrt", "x86_64_windows", folder: RuntimeBuilder::Windows::RUBY) do |stage|
      assert_equal %w[
        RUBY_DESCRIPTION
        notices/outfit/NOTICES.txt
        notices/outfit/sbom.spdx.json
        notices/outfit/sources/example/BUILD.txt
        ruby/lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb
        ruby/lib/ruby/4.1.0+8/set.rb
      ], files(stage)
      refute_path_exists File.join(stage, "ruby", "notices")
    end
  end

  # Yields a runtime's folder with an archive shaped as Outfit's for
  # +outfit+ is unpacked into it, for +platform+.
  private def unpacked(platform, outfit, **)
    Dir.mktmpdir do |dir|
      ruby = File.join(dir, "ruby-#{outfit}")
      {
        "lib/ruby/4.1.0+8/set.rb" => "class Set; end\n",
        "notices/NOTICES.txt" => "notices\n",
        "notices/sbom.spdx.json" => "{}\n",
        "notices/sources/example/BUILD.txt" => "how it was built\n",
        "RUBY_DESCRIPTION" => "ruby 4.1.0dev\n",
      }.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(ruby, path)))
        File.write(File.join(ruby, path), text)
      end
      archive = File.join(dir, "ruby.tar.gz")
      system("tar", "-czf", File.basename(archive), "ruby-#{outfit}", chdir: dir, exception: true)
      builder = RuntimeBuilder.new(platform: Fledge::Platform.find(platform), work: File.join(dir, "work"))
      builder.define_singleton_method(:fetch_pin) { |_pin| archive }
      stage = File.join(dir, "stage")

      capture_subprocess_io { RuntimeBuilder::OutfitArchive.new(builder).unpack(stage, **) }
      yield stage
    end
  end

  private def files(stage)
    Dir.glob("**/*", base: stage).select { |path| File.file?(File.join(stage, path)) }.sort
  end
end
