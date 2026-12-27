# frozen_string_literal: true

require "digest"
require "open3"
require "rubygems/package"
require_relative "test_helper"
require_relative "support/assembly"

# The gem for the platform ruby that each build writes beside its
# platform's gem (issue 686). RubyGems and Bundler take it on a computer
# that the app has no build for, where its installation stops and says so.
# test/integration/no_build_gem_test.rb installs one.
class NoBuildGemTest < Minitest::Test
  KDL = <<~KDL
    version "2.0.0-beta.1"
    description "Checks alibis"
    publisher "Example, Inc."
    homepage "https://example.com"
    license "MIT"
    links {
        source "https://github.com/example/alibi"
    }
    packages {
        rubygems "alibi"
    }
  KDL

  def test_each_platforms_build_writes_the_same_bytes
    Dir.mktmpdir do |dir|
      sums = Fledge::Platform.names.map { |name| Digest::SHA256.file(written(dir, Fledge::Platform.find(name))).hexdigest }

      assert_equal 1, sums.uniq.size
    end
  end

  # A gzip header has a byte for the system that wrote it, which Ruby
  # writes otherwise on Windows (RFC 1952).
  def test_no_part_of_the_gem_says_which_system_wrote_it
    Dir.mktmpdir do |dir|
      systems = {} # : Hash[String, Integer?]
      File.open(written(dir), "rb") do |file|
        Gem::Package::TarReader.new(file) { |tar| tar.each { |entry| systems[entry.full_name] = entry.read.getbyte(9) } }
      end

      assert_equal({ "metadata.gz" => 255, "data.tar.gz" => 255, "checksums.yaml.gz" => 255 }, systems)
    end
  end

  def test_it_is_for_the_platform_ruby_says_what_the_platforms_gem_says_and_has_no_command
    Dir.mktmpdir do |dir|
      path = written(dir)
      spec = Gem::Package.new(path).spec

      assert_equal "alibi-2.0.0.pre.beta.1.gem", File.basename(path)
      assert_equal ["ruby", [], [], ["ext/extconf.rb"]], [spec.platform, spec.executables, spec.dependencies, spec.extensions]
      assert_equal ["Checks alibis", ["Example, Inc."], "https://example.com", ["MIT"], { "source_code_uri" => "https://github.com/example/alibi" }],
        [spec.summary, spec.authors, spec.homepage, spec.licenses, spec.metadata]
      assert_predicate spec.required_rubygems_version, :none?
      assert_predicate spec.required_ruby_version, :none?
      assert_equal ["ext/extconf.rb"], Gem::Package.new(path).contents
    end
  end

  def test_a_build_removes_the_one_an_earlier_build_wrote
    Dir.mktmpdir do |dir|
      assert_includes Fledge::Packages.for(app(dir), Fledge::Platform.find("arm64-darwin")).file_patterns, "alibi-2.0.0.pre.beta.1.gem"
    end
  end

  # The platform is written as gem list writes a build's, so that a person
  # can look for it there.
  def test_its_installation_stops_and_says_which_platform_the_computer_is_and_what_to_run
    { "arm64-darwin-25" => "arm64-darwin", "x86_64-linux" => "x86_64-linux-gnu", "x86_64-linux-musl" => "x86_64-linux-musl", "x64-mingw-ucrt" => "x64-mingw-ucrt" }.each do |computer, platform|
      said, status = installed_on(computer, "1.2.3")

      assert_equal [1, <<~SAID], [status.exitstatus, said.delete("\r")]
        alibi 1.2.3 wasn't installed. This gem is for computers that alibi has no build for, and has no app in it.

        This computer's platform is #{platform}. To list the platforms that alibi has builds for, run this ("ruby" in the list is this gem):

            gem list --remote --exact alibi

        If #{platform} is in the list, run these in your project, whose Gemfile.lock lacks it:

            bundle lock --add-platform #{platform}
            bundle install

        If it isn't, alibi can't be installed on this computer.
      SAID
    end
  end

  # gem list passes over a prerelease that it isn't asked for.
  def test_a_prerelease_is_listed_with_the_flag_it_takes
    said, = installed_on("arm64-darwin-25", "2.0.0-beta.1")

    assert_includes said, "    gem list --remote --exact --prerelease alibi\n"
  end

  # What the gem's extconf.rb says on the platform +computer+, as RubyGems
  # runs it, with its status.
  private def installed_on(computer, version)
    Dir.mktmpdir do |dir|
      Gem::Package.new(written(dir, version:)).extract_files(File.join(dir, "gem"))
      stand_in = File.join(dir, "computer.rb")
      File.write(stand_in, "def (Gem::Platform).local(...) = new(#{computer.dump})\n")
      Open3.capture2e({ "RUBYOPT" => nil }, RbConfig.ruby, "-r", stand_in, "extconf.rb", chdir: File.join(dir, "gem", "ext"))
    end
  end

  private def app(dir, version = "2.0.0-beta.1")
    root = File.join(dir, "alibi")
    unless File.directory?(root)
      FakeApp.write(dir, "alibi")
      File.write(File.join(root, "fledge.kdl"), KDL.sub("2.0.0-beta.1", version))
    end
    Fledge::App.at(root)
  end

  # The path of the gem that a build for +platform+ writes.
  private def written(dir, platform = Fledge::Platform.find("x86_64-linux"), version: "2.0.0-beta.1")
    folder = File.join(dir, platform.to_s, "Alibi")
    FileUtils.mkdir_p(folder)
    Fledge::Packages.for(app(dir, version), platform).write(folder, work: File.join(dir, "work-#{platform}"), glibc: nil).last
  end
end
