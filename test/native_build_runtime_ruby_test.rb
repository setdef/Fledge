# frozen_string_literal: true

require_relative "test_helper"
require "stringio"

# The environment Fledge::NativeBuild runs the runtime's Ruby in, read
# by RubyGems' own path rules; no Ruby is started.
class NativeBuildRuntimeRubyTest < Minitest::Test
  def env(from, prefix: "/rubies/4.1.0")
    ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Fledge::Runtimes.new(env: {}),
      work: "/work", log: StringIO.new, env: from, prefix:)
    ruby.env
  end

  # Runs the Ruby of +platform+'s runtime on a computer with +glibc+, and
  # returns the message of the error it raises: that no runtime is there,
  # when nothing stops it before it looks for one.
  def refusal(platform, glibc, opt_in: false)
    Dir.mktmpdir do |dir|
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find(platform), runtimes: Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir }, opt_in:),
        work: dir, log: StringIO.new, env: {}, glibc:)
      assert_raises(Fledge::Error) { ruby.run([]) }.message
    end
  end

  # The runtime's Ruby doesn't start on a Linux older than its floor, so
  # the build says so, and not that a gem did not compile.
  def test_a_computer_whose_glibc_is_older_than_the_runtimes_floor_is_told_what_to_do
    assert_equal "the runtime's Ruby, which compiles the app's gems and writes their executables, needs glibc 2.39 or newer, and this computer has glibc 2.36. " \
      "Build on a newer Linux, such as AlmaLinux 10, or opt in to the licenses of aarch64-linux's opt-in runtime, which needs glibc 2.28, with " \
      "accept-additional-license-obligations { opt-in-components } in fledge.kdl.", refusal("aarch64-linux", "2.36")
    assert_match(/has glibc 2\.17\. Build on a newer Linux, such as AlmaLinux 8\.\z/, refusal("x86_64-linux", "2.17"))
  end

  def test_a_computer_at_the_floor_or_without_glibc_runs_the_runtimes_ruby
    [["aarch64-linux", "2.39"], ["aarch64-linux", "2.36", { opt_in: true }], ["x86_64-linux", "2.28"], ["arm64-darwin", nil]].each do |platform, glibc, options = {}|
      assert_match(/\AFLEDGE_RUNTIME_DIR is .*, which has no fledge-runtime-/, refusal(platform, glibc, **options), platform)
    end
  end

  # jdx/ruby's rbconfig.rb, mise's Ruby by default, puts its own
  # lib/pkgconfig first in PKG_CONFIG_PATH whenever it loads
  # (libexec/package.rb, rbconfig_portability_patch, at jdx/ruby
  # 09c4b6b), which it does in the process that runs fledge build; a
  # gem's pkg-config then found that Ruby's own static OpenSSL. What a
  # gem links must not depend on which Ruby ran the build.
  def test_the_folders_the_developers_ruby_adds_to_pkg_config_path_stay_out
    path = ["/opt/homebrew/lib/pkgconfig", "/usr/local/lib/pkgconfig"].join(File::PATH_SEPARATOR)
    under_jdx = env({ "PKG_CONFIG_PATH" => ["/rubies/4.1.0/lib/pkgconfig", path].join(File::PATH_SEPARATOR) })
    elsewhere = env({ "PKG_CONFIG_PATH" => path })

    assert_equal path, under_jdx.fetch("PKG_CONFIG_PATH")
    assert_equal elsewhere.fetch("PKG_CONFIG_PATH", path), under_jdx.fetch("PKG_CONFIG_PATH")
  end

  def test_a_pkg_config_path_of_only_the_developers_ruby_is_dropped
    found = env({ "PKG_CONFIG_PATH" => "/rubies/4.1.0/lib/pkgconfig" })

    assert_equal({ "PKG_CONFIG_PATH" => nil }, found.slice("PKG_CONFIG_PATH"))
  end

  # A runtime that holds the headers, static libraries, and pkg-config
  # files of the OpenSSL and libyaml its Ruby was built with puts them
  # before the computer's, for a gem that asks pkg-config and for one
  # that looks for a header by name, as Puma does for each.
  def test_the_runtimes_libraries_for_gems_come_before_the_computers
    Dir.mktmpdir do |dir|
      runtime = File.join(dir, "fledge-runtime")
      FileUtils.mkdir_p([File.join(runtime, "lib", "pkgconfig"), File.join(runtime, "include", "openssl"), File.join(runtime, "bin")])
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Fledge::Runtimes.new(env: {}),
        work: dir, log: StringIO.new, env: { "PKG_CONFIG_PATH" => "/opt/homebrew/lib/pkgconfig", "CPATH" => "/opt/include" },
        prefix: "/rubies/4.1.0")
      ruby.instance_variable_set(:@ruby, File.join(runtime, "bin", "ruby"))

      found = ruby.env

      assert_equal [File.join(runtime, "lib", "pkgconfig"), "/opt/homebrew/lib/pkgconfig"].join(File::PATH_SEPARATOR), found.fetch("PKG_CONFIG_PATH")
      assert_equal [File.join(runtime, "include"), "/opt/include"].join(File::PATH_SEPARATOR), found.fetch("CPATH")
    end
  end

  # With neither search path set, the runtime's folder is all of each.
  def test_the_runtimes_libraries_for_gems_are_the_search_paths_when_none_is_set
    Dir.mktmpdir do |dir|
      runtime = File.join(dir, "fledge-runtime")
      FileUtils.mkdir_p([File.join(runtime, "lib", "pkgconfig"), File.join(runtime, "include", "openssl"), File.join(runtime, "bin")])
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Fledge::Runtimes.new(env: {}),
        work: dir, log: StringIO.new, env: {}, prefix: "/rubies/4.1.0")
      ruby.instance_variable_set(:@ruby, File.join(runtime, "bin", "ruby"))

      found = ruby.env

      assert_equal [File.join(runtime, "lib", "pkgconfig"), File.join(runtime, "include")], found.values_at("PKG_CONFIG_PATH", "CPATH")
    end
  end

  # A Windows runtime holds them in its ruby folder, beside bin\ruby.exe,
  # and a gem's build finds them there as on every other desktop.
  def test_a_windows_runtimes_libraries_for_gems_come_before_the_computers
    Dir.mktmpdir do |dir|
      ruby_folder = File.join(dir, "fledge-runtime", "ruby")
      FileUtils.mkdir_p([File.join(ruby_folder, "lib", "pkgconfig"), File.join(ruby_folder, "include", "openssl"), File.join(ruby_folder, "bin")])
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x64-mingw-ucrt"), runtimes: Fledge::Runtimes.new(env: {}),
        work: dir, log: StringIO.new, env: { "PKG_CONFIG_PATH" => "C:/tools/pkgconfig", "CPATH" => "C:/tools/include" }, prefix: "C:/Ruby")
      ruby.instance_variable_set(:@ruby, File.join(ruby_folder, "bin", "ruby.exe"))

      found = ruby.env

      assert_equal [File.join(ruby_folder, "lib", "pkgconfig"), "C:/tools/pkgconfig"].join(File::PATH_SEPARATOR), found.fetch("PKG_CONFIG_PATH")
      assert_equal [File.join(ruby_folder, "include"), "C:/tools/include"].join(File::PATH_SEPARATOR), found.fetch("CPATH")
    end
  end

  def test_a_runtime_with_no_libraries_for_gems_leaves_the_search_paths_alone
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "fledge-runtime", "bin"))
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Fledge::Runtimes.new(env: {}),
        work: dir, log: StringIO.new, env: { "CPATH" => "/opt/include" }, prefix: "/rubies/4.1.0")
      ruby.instance_variable_set(:@ruby, File.join(dir, "fledge-runtime", "bin", "ruby"))

      refute_includes ruby.env.keys, "CPATH"
      refute_includes ruby.env.keys, "PKG_CONFIG_PATH"
    end
  end

  # A prelude that has NativeBuild::SCRIPT set up Windows' build on any
  # system, with no MSYS2 named by this computer's environment.
  ON_WINDOWS = <<~RUBY
    def Gem.win_platform? = true
    Object.send(:remove_const, :RUBY_PLATFORM)
    RUBY_PLATFORM = "x64-mingw-ucrt"
    ENV.delete("MSYS2_PATH")
  RUBY

  # What ends the same script: the folder of the MSYS2 it found, as the
  # run's one result.
  FOUND = %(File.write(plan.fetch("result"), JSON.generate([ENV.fetch("RI_DEVKIT")]))\n)

  # RubyInstaller keeps MSYS2 in the developer's Ruby's folder, where
  # bundle install finds it. The runtime's Ruby runs the script that
  # compiles gems, and its folder never holds one, so a build that looks
  # there takes another MSYS2 of the computer's, or finds none.
  def test_a_windows_build_finds_the_msys2_in_the_developers_rubys_folder
    Dir.mktmpdir do |dir|
      msys2 = File.join(dir, "Ruby41-x64", "msys64")
      FileUtils.mkdir_p(File.join(msys2, "usr", "bin"))
      File.write(File.join(msys2, "usr", "bin", "msys-2.0.dll"), "")
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x64-mingw-ucrt"), runtimes: Fledge::Runtimes.new(env: {}),
        work: dir, log: StringIO.new, env: ENV, prefix: File.dirname(msys2))
      ruby.instance_variable_set(:@ruby, RbConfig.ruby)

      found = ruby.run([], source: ON_WINDOWS + Fledge::NativeBuild::SCRIPT + FOUND)

      assert_equal [msys2.tr("/", "\\")], found
    end
  end

  # A folder whose name only begins with the prefix's is another one.
  def test_a_folder_beside_the_developers_ruby_stays
    path = "/rubies/4.1.0-other/lib/pkgconfig"

    assert_equal path, env({ "PKG_CONFIG_PATH" => path }).fetch("PKG_CONFIG_PATH", path)
  end

  def test_the_developers_ruby_settings_stay_out
    found = env({ "RUBYOPT" => "-rbundler/setup", "GEM_PATH" => "/mine", "BUNDLE_GEMFILE" => "/Gemfile", "PATH" => "/bin" })

    assert_equal({ "RUBYOPT" => nil, "GEM_HOME" => "/work/gems", "BUNDLE_GEMFILE" => nil }, found.slice("RUBYOPT", "GEM_HOME", "BUNDLE_GEMFILE"))
    refute_includes found.values, "/mine"
  end

  # Gem::Ext::RakeBuilder runs the rake that Gem.bin_path finds, which a
  # Rakefile's gem need not lock (rake_builder.rb, lines 22 to 31, at
  # RubyGems 4.1.0.beta2); the runtime bundles one, as gem install on
  # the runtime's Ruby finds it.
  def test_rubygems_finds_the_builds_gems_first_and_then_the_runtimes_own
    found = env({})

    path = Gem::PathSupport.new(found.slice("GEM_HOME", "GEM_PATH")).path

    assert_equal "/work/gems", path.first
    assert_includes path, Gem.default_dir
  end

  # RubyGems 4.1 (4.1.0.beta2 and beta3) reads a packed gem's metadata
  # with its own YAML parser, which gives its names as BINARY strings;
  # Psych, which RUBYGEMS_USE_PSYCH chooses, gives them as UTF-8, as
  # RubyGems 4.0 did (gems.md, "Compiling native gems").
  def test_rubygems_reads_a_gems_metadata_with_psych_whatever_the_developer_set
    assert_equal "true", env({ "RUBYGEMS_USE_PSYCH" => "false" }).fetch("RUBYGEMS_USE_PSYCH")
  end
end
