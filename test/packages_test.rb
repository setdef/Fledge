# frozen_string_literal: true

require "open3"
require "rubygems/package"
require_relative "test_helper"
require_relative "support/assembly"

# The packages fledge.kdl's packages node asks a build for, written from
# fake runtimes. test/integration/packages_test.rb installs one with its
# package manager and runs the app through it.
class PackagesTest < Minitest::Test
  include AssemblyHelpers

  MUSL = Fledge::Platform.find("x86_64-linux-musl")

  def project(dir, kdl, name: "alibi")
    root = FakeApp.write(dir, name)
    File.write(File.join(root, "fledge.kdl"), kdl)
    root
  end

  KDL = <<~KDL
    version "2.0.0-beta.1"
    description "Checks alibis"
    publisher "Example, Inc."
    homepage "https://example.com"
    license "MIT OR Apache-2.0"
    links {
        source "https://github.com/example/alibi"
        changelog "https://example.com/changes"
        issues "https://example.com/issues"
    }
    packages {
        rubygems "alibi"
    }
  KDL

  def built(dir, root, platform: LINUX)
    out = File.join(dir, "dist")
    assembly = Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime: FakeRuntime.write(dir, platform), out:)
    assembly.call
    assembly.beside_archive
  end

  def contents(gem_path)
    Gem::Package.new(gem_path).contents
  end

  def refusal(dir, root, platform: LINUX)
    assert_raises(Fledge::Error) { Fledge::Packages.for(Fledge::App.at(root), platform).check }.message
  end

  def test_a_project_that_asks_for_none_gets_none
    unix!
    Dir.mktmpdir do |dir|
      assert_empty built(dir, project(dir, "description \"x\"\n"))
    end
  end

  def test_a_project_that_asks_for_rubygems_gets_a_gem_of_the_platform_beside_the_archive
    unix!
    Dir.mktmpdir do |dir|
      paths = built(dir, project(dir, KDL))

      gem = File.join(dir, "dist", "alibi-2.0.0.pre.beta.1-x86_64-linux-gnu.gem")
      assert_equal [gem], paths
      spec = Gem::Package.new(gem).spec
      assert_equal ["alibi", "2.0.0.pre.beta.1", "x86_64-linux-gnu"], [spec.name, spec.version.to_s, spec.platform.to_s]
      assert_equal ["Checks alibis", ["Example, Inc."], "https://example.com", %w[MIT Apache-2.0]],
        [spec.summary, spec.authors, spec.homepage, spec.licenses]
      assert_equal({
"source_code_uri" => "https://github.com/example/alibi",
"changelog_uri" => "https://example.com/changes",
"bug_tracker_uri" => "https://example.com/issues",
}, spec.metadata)
      assert_equal [["alibi"], ["lib"], []], [spec.executables, spec.require_paths, spec.dependencies]
      held = contents(gem)
      assert_includes held, "exe/alibi"
      assert_includes held, "lib/fledge_app/alibi.rb"
      assert_includes held, "libexec/Alibi"
      assert_includes held, "libexec/fledge.cfg"
      assert_includes held, "libexec/app/main.rb"
      assert_equal ["Alibi-x86_64-linux", "Alibi-x86_64-linux.tar.gz", File.basename(gem)], left_in(dir).sort, "no work folder is left"
    end
  end

  def test_a_gem_for_musl_is_for_musl_alone
    unix!
    Dir.mktmpdir do |dir|
      assert_equal ["alibi-2.0.0.pre.beta.1-x86_64-linux-musl.gem"], built(dir, project(dir, KDL), platform: MUSL).map { |path| File.basename(path) }
    end
  end

  def test_a_gem_for_a_mac_is_named_as_rubygems_names_the_platform
    unix!
    Dir.mktmpdir do |dir|
      assert_equal ["alibi-2.0.0.pre.beta.1-arm64-darwin.gem"], built(dir, project(dir, KDL), platform: MACOS).map { |path| File.basename(path) }
    end
  end

  def test_the_starter_runs_the_apps_program_with_the_words_it_was_given
    unix!
    Dir.mktmpdir do |dir|
      gem = built(dir, project(dir, KDL)).first
      package = Gem::Package.new(gem)
      package.extract_files(File.join(dir, "installed"))
      starter = File.join(dir, "installed", "libexec", "Alibi")
      File.write(starter, "#!/bin/sh\nfor word in \"$@\"; do echo \"$word\"; done\nexit 3\n")

      out, status = Open3.capture2(RbConfig.ruby, File.join(dir, "installed", "exe", "alibi"), "it's", "a b", "*", "")

      assert_equal ["it's\na b\n*\n\n", 3], [out, status.exitstatus]
    end
  end

  def test_each_program_of_several_gets_a_command_of_its_name
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, %(#{KDL}program "main.rb" name="alibi"\nprogram "bin/check"\n))
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.write(File.join(root, "bin/check"), "")

      spec = Gem::Package.new(built(dir, root).first).spec

      assert_equal %w[alibi check], spec.executables
    end
  end

  def test_an_app_of_one_program_takes_the_name_fledge_kdl_gives_as_its_command
    unix!
    Dir.mktmpdir do |dir|
      spec = Gem::Package.new(built(dir, project(dir, "name \"greet\"\n#{KDL.sub('rubygems "alibi"', 'rubygems "greet-cli"')}")).first).spec

      assert_equal ["greet-cli", ["greet"]], [spec.name, spec.executables]
    end
  end

  def test_a_windowed_program_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir, "kind windowed\nidentifier \"com.example.Alibi\"\ndescription \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: Alibi is windowed.*installers/, refusal(dir, root))
    end
  end

  def test_a_package_with_no_description_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "publisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems needs a description.*description "/, refusal(dir, root))
    end
  end

  def test_a_gem_with_no_author_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "description \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems needs a publisher.*publisher "/, refusal(dir, root))
    end
  end

  def test_a_command_that_is_not_one_word_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir, "name \"Kitchen Timer\"\ndescription \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: .*Kitchen Timer.*one word.*name/, refusal(dir, root))
    end
  end

  def test_what_rubygems_itself_refuses_is_refused_before_anything_is_compiled
    Dir.mktmpdir do |dir|
      root = project(dir, "description \"x\"\npublisher \"x\"\nlinks { source \"http://localhost/alibi\" }\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems: RubyGems can't take this gem: .*source_code_uri/, refusal(dir, root))
    end
  end

  def test_a_build_removes_the_gem_an_earlier_build_left_when_it_fails
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, KDL)
      gem = built(dir, root).first
      runtime = FakeRuntime.write(dir, LINUX, extra: [Fledge::Entry.file("app/main.rb", "x")])

      assert_raises(Fledge::Error) { Fledge::Assembly.new(app: Fledge::App.at(root), platform: LINUX, runtime:, out: File.join(dir, "dist")).call }

      refute_path_exists gem
    end
  end
end
