# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/assembly"
require_relative "../support/gem_server"
require "open3"

# The gems of an app, installed from a gem server with this Ruby's gem and
# bundle (issue 686): the one for computers with no build stops where the
# app has none, and lets a project lock the platform ruby where it has one.
class NoBuildGemInstallTest < Minitest::Test
  HERE = Fledge::Platform.local
  # A platform whose build this computer can't take.
  ELSEWHERE = Fledge::Platform.find((HERE.os == "darwin") ? "x86_64-linux" : "arm64-darwin")

  def test_on_a_computer_with_no_build_gem_and_bundler_stop_say_so_and_leave_no_command
    with_a_server_of(ELSEWHERE) do |dir, server|
      File.write(File.join(dir, "Gemfile"), "source \"#{server.url}\"\ngem \"alibi\"\n")

      { "gem" => ["install", "--no-document", "--clear-sources", "--source", server.url, "alibi"], "bundle" => ["install"] }.each do |program, words|
        said, status = person(dir, program, *words)

        refute_predicate status, :success?
        # Bundler wraps what a gem says, where the line is full.
        said = said.split.join(" ")
        assert_includes said, "This gem is for computers that alibi has no build for"
        assert_includes said, "gem list --remote --exact alibi"
        assert_empty Dir.glob(File.join(dir, "home", "{bin,specifications}", "*"))
      end
    end
  end

  # A phone's project locks the platform ruby.
  def test_a_project_that_locks_ruby_gets_this_computers_build
    with_a_server_of(HERE, ELSEWHERE) do |dir, server|
      File.write(File.join(dir, "Gemfile"), "source \"#{server.url}\"\ngem \"alibi\"\n")
      run_as_said(dir, "bundle", "lock", "--add-platform", "ruby")

      assert_match(/^  ruby$/, File.read(File.join(dir, "Gemfile.lock"))[/^PLATFORMS\n(?:  .*\n)+/])
      run_as_said(dir, "bundle", "install")
      assert_installed(dir)
    end
  end

  # Bundler takes the platform ruby from a lockfile that has it and only
  # other computers' platforms, though the app has a build for this one. On
  # Windows it does so only when it is frozen, and else adds the platform.
  def test_a_project_whose_lockfile_lacks_this_computer_gets_its_build_once_it_runs_what_the_gem_says
    with_a_server_of(HERE, ELSEWHERE) do |dir, server|
      File.write(File.join(dir, "Gemfile"), "source \"#{server.url}\"\ngem \"alibi\"\n")
      gem_platform = Fledge::Packages::RubyGem.gem_platform(ELSEWHERE)
      File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: #{server.url}\n  specs:\n    alibi (1.2.3)\n    alibi (1.2.3-#{gem_platform})\n\n" \
        "PLATFORMS\n  #{gem_platform}\n  ruby\n\nDEPENDENCIES\n  alibi\n")

      said, status = person(dir, "bundle", "install", env: { "BUNDLE_FROZEN" => "true" })
      refute_predicate status, :success?
      command = said.split.join(" ")[/bundle lock --add-platform \S+/].to_s

      run_as_said(dir, *command.split)
      run_as_said(dir, "bundle", "install")
      assert_installed(dir)
    end
  end

  # Yields a folder of a person's, and a server that has the gems which the
  # builds of an app for +platforms+ write.
  private def with_a_server_of(*platforms)
    Dir.mktmpdir do |dir|
      app = Fledge::App.at(project(dir))
      gems = platforms.flat_map do |platform|
        folder = File.join(dir, platform.to_s, "Alibi")
        FileUtils.mkdir_p(folder)
        Fledge::Packages.for(app, platform).write(folder, work: File.join(dir, "work-#{platform}"), glibc: nil)
      end
      server = GemServer.new(gems.uniq { |path| File.basename(path) })
      FileUtils.mkdir_p(File.join(dir, "person"))
      yield File.join(dir, "person"), server
    ensure
      server&.stop
    end
  end

  private def project(dir)
    root = FakeApp.write(dir, "alibi")
    File.write(File.join(root, "fledge.kdl"), "version \"1.2.3\"\ndescription \"Checks alibis\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")
    root
  end

  # What +program+, gem or bundle, prints and its status when a person runs
  # it in the folder +dir+, with none of this test's bundle or settings.
  private def person(dir, program, *words, env: {})
    scrubbed = ENV.keys.grep(/\A(?:BUNDLE|GEM|RUBYOPT\z|RUBYLIB\z)/).to_h { |name| [name, nil] }
    home = File.join(dir, "home")
    Open3.capture2e({ **scrubbed, "GEM_HOME" => home, "GEM_PATH" => home, "GEMRC" => File::NULL, "BUNDLE_USER_HOME" => File.join(dir, "bundle"), **env },
      RbConfig.ruby, "-S", program, *words, chdir: dir)
  end

  private def run_as_said(dir, *command)
    said, status = person(dir, *command)
    assert_predicate status, :success?, said
  end

  private def assert_installed(dir)
    name = "alibi-1.2.3-#{Fledge::Packages::RubyGem.gem_platform(HERE)}"
    assert_equal ["#{name}.gemspec"], Dir.children(File.join(dir, "home", "specifications"))
    assert_path_exists File.join(dir, "home", "bin", "alibi")
  end
end
