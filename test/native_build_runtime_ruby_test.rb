# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require "stringio"
require_relative "support/stand_in_program"

# The runtime's Ruby that Fledge::NativeBuild runs, and the environment it
# runs in, read by RubyGems' own path rules.
class NativeBuildRuntimeRubyTest < Minitest::Test
  def env(from, prefix: "/rubies/4.1.0")
    ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Fledge::Runtimes.new,
      work: "/work", log: StringIO.new, env: from, prefix:)
    ruby.env
  end

  # Runs the Ruby of +platform+'s runtime on a computer with +glibc+, and
  # returns the message of the error it raises: that no runtime is there,
  # when nothing stops it before it looks for one.
  def refusal(platform, glibc, opt_in: false)
    Dir.mktmpdir do |dir|
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: Fledge::Platform.find(platform), runtimes: Fledge::Runtimes.new(folder: dir, opt_in:),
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
      assert_match(/\AFLEDGE_RUNTIME_DIR is .*, which has no fledge-kit-/, refusal(platform, glibc, **options), platform)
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

  # The runtimes a RuntimeRuby takes its runtime from: one archive, for
  # this computer's platform, as Fledge::Runtimes finds it.
  StandInRuntimes = Data.define(:file) do
    def archive(_platform) = file
    def linux_floor(_platform) = nil
  end

  # This computer's platform, and runtimes of one runtime for it whose
  # Ruby is a stand-in that loads the script it is given with this
  # process's Ruby, and which holds the pkg-config and include folders of
  # the libraries its Ruby was built with when +libraries+ is true.
  def runtime_with_a_ruby(dir, libraries: true, platform: Fledge::Platform.local)
    top = File.join(dir, "runtime", "fledge-runtime")
    prefix = platform.windows? ? File.join(top, "ruby") : top
    StandInProgram.write(File.join(prefix, "bin", platform.executable("ruby")), "$0 = ARGV.shift\nload $0\n")
    FileUtils.mkdir_p([File.join(prefix, "lib", "pkgconfig"), File.join(prefix, "include")]) if libraries
    [platform, StandInRuntimes.new(Fledge::Archive.pack(top, to: File.join(dir, "runtime.tar.gz")))]
  end

  # What the runtime's Ruby, unpacked into +work+, holds at +path+.
  def unpacked(work, platform, *path)
    File.join(work, "ruby", "fledge-runtime", *(platform.windows? ? ["ruby"] : []), *path)
  end

  # A script for RuntimeRuby#run that answers the PKG_CONFIG_PATH and
  # CPATH it ran with.
  SEARCH_PATHS = <<~RUBY
    require "json"
    plan = JSON.parse(File.read(ARGV.fetch(0)))
    File.write(plan.fetch("result"), JSON.generate(ENV.values_at("PKG_CONFIG_PATH", "CPATH")))
  RUBY

  def test_the_runtimes_libraries_for_gems_come_before_the_computers
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir)
      work = File.join(dir, "work")
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work:, log: StringIO.new,
        env: ENV.to_h.merge("PKG_CONFIG_PATH" => "/opt/homebrew/lib/pkgconfig", "CPATH" => "/opt/include"), glibc: nil)

      found = ruby.run([], source: SEARCH_PATHS)

      assert_equal [
        [unpacked(work, platform, "lib", "pkgconfig"), "/opt/homebrew/lib/pkgconfig"].join(File::PATH_SEPARATOR),
        [unpacked(work, platform, "include"), "/opt/include"].join(File::PATH_SEPARATOR),
      ], found
    end
  end

  def test_the_runtimes_libraries_for_gems_are_the_search_paths_when_none_is_set
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir)
      work = File.join(dir, "work")
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work:, log: StringIO.new, env: ENV.to_h.except("PKG_CONFIG_PATH", "CPATH"),
        glibc: nil)

      assert_equal [unpacked(work, platform, "lib", "pkgconfig"), unpacked(work, platform, "include")], ruby.run([], source: SEARCH_PATHS)
    end
  end

  def test_a_runtime_with_no_libraries_for_gems_leaves_the_search_paths_alone
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir, libraries: false)
      kept = %w[PKG_CONFIG_PATH CPATH].to_h { |name| [name, ENV[name]] }
      ENV.update("PKG_CONFIG_PATH" => "/opt/homebrew/lib/pkgconfig", "CPATH" => "/opt/include")
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work: File.join(dir, "work"), log: StringIO.new, env: ENV.to_h, glibc: nil)

      assert_equal ["/opt/homebrew/lib/pkgconfig", "/opt/include"], ruby.run([], source: SEARCH_PATHS)
    ensure
      ENV.update(kept) if kept
    end
  end

  # NativeBuild's own script, with no gem to compile, answers that it
  # compiled none. Where it would put a Windows build's MSYS2 tools or
  # GCC's static C++ runtime where the gems link it, it finds an MSYS2
  # of no libraries and no compiler, so it copies nothing into this
  # process's Ruby.
  def test_the_build_script_with_no_gem_to_compile_compiles_none
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir)
      msys2 = File.join(dir, "msys64")
      Fledge::Entry.file("usr/bin/msys-2.0.dll", "").write_into(msys2)
      kept = %w[PATH MSYS2_PATH].to_h { |name| [name, ENV[name]] }
      ENV.update("PATH" => archivers_alone(dir), "MSYS2_PATH" => msys2)
      log = StringIO.new
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work: File.join(dir, "work"), log:, env: ENV.to_h, glibc: nil)

      assert_equal [], ruby.run([])
      assert_empty log.string
    ensure
      ENV.update(kept) if kept
    end
  end

  # A folder for PATH that holds links to the tar and gzip on PATH, which
  # unpack a runtime, and no compiler. Windows' tar, in System32, needs
  # none.
  def archivers_alone(dir)
    folder = FileUtils.mkdir_p(File.join(dir, "archivers")).first
    return folder if Gem.win_platform?

    %w[tar gzip].each do |tool|
      found = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |each| File.join(each, tool) }.find { |path| File.executable?(path) }
      File.symlink(found, File.join(folder, tool)) if found
    end
    folder
  end

  # Builds a gem whose extconf.rb raises, with PATH holding +tools+ (names
  # of programs that answer --version) beside what unpacks the runtime, and
  # returns this computer's platform and the error.
  def stubborn_build(dir, tools: [])
    platform, runtimes = runtime_with_a_ruby(dir)
    msys2 = File.join(dir, "msys64")
    Fledge::Entry.file("usr/bin/msys-2.0.dll", "").write_into(msys2)
    path = archivers_alone(dir)
    tools.each { |tool| StandInProgram.write(File.join(path, Gem.win_platform? ? "#{tool}.exe" : tool), "") }
    kept = %w[PATH MSYS2_PATH MAKE make].to_h { |name| [name, ENV[name]] }
    ENV.update("PATH" => path, "MSYS2_PATH" => msys2, "MAKE" => nil, "make" => nil)
    gem = FakeGem.build(dir, "stubborn", "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise \"no\"\n" })
    ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work: File.join(dir, "work"), log: StringIO.new, env: ENV.to_h, glibc: nil)

    [platform, assert_raises(Fledge::GemError) { ruby.run([{ "gem" => gem.path, "build_args" => [] }]) }]
  ensure
    ENV.update(kept) if kept
  end

  # The error names the gem whose extension failed, for the build to say
  # more about it (CarriedVersions).
  def test_a_gem_whose_extension_does_not_compile_is_named_by_the_error
    Dir.mktmpdir do |dir|
      platform, error = stubborn_build(dir, tools: [RbConfig::CONFIG.fetch("CC").shellsplit.first, "make"])

      assert_equal ["stubborn"], error.gems
      assert_equal "gem stubborn-1.0.0's extension did not compile for #{platform}; the compiler's output is above", error.message
    end
  end

  def test_a_computer_with_no_compiler_or_make_is_told_so_with_what_to_install
    Dir.mktmpdir do |dir|
      platform, error = stubborn_build(dir)

      missing = { "compiler" => RbConfig::CONFIG.fetch("CC"), "make" => "make" }
      assert_includes error.message, Fledge::NativeBuild::Toolchain.lack(missing)
      assert_includes error.message, platform.windows? ? "pacman -S --needed #{packages.fetch(:package_prefix)}-toolchain make" : "Install "
    end
  end

  def packages = Fledge::NativeBuild::Msys2::ENVIRONMENTS.fetch(Fledge::Platform.local.name)

  # No runtime is there, so a check that waited for one would say so.
  def test_a_windows_computer_with_no_msys2_is_refused_before_a_runtime_is_looked_for
    windows = Fledge::Platform.find("x64-mingw-ucrt")
    [nil, "C:/msys64"].each do |msys2|
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform: windows, runtimes: StandInRuntimes.new(nil), work: "/work", log: StringIO.new, env: {},
        glibc: nil, msys2: -> { msys2 })

      msys2 ? assert_nil(ruby.check({})) : assert_raises(Fledge::GemError) { ruby.check({}) }
    end
  end

  # The gem's gemspec says which packages of MSYS2 it needs, and MSYS2's pacman
  # which of them it lacks.
  def test_a_windows_computer_whose_msys2_lacks_a_package_is_told_which
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir, platform: Fledge::Platform.find("x64-mingw-ucrt"))
      msys2 = File.join(dir, "msys64")
      Fledge::Entry.file("usr/bin/msys-2.0.dll", "").write_into(msys2)
      StandInProgram.write(File.join(msys2, "usr", "bin", "pacman.exe"), "puts ARGV.drop(1)\nexit 127\n")
      gem = FakeGem.build(dir, "stubborn", "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise \"no\"\n" },
        metadata: { "msys2_mingw_dependencies" => "postgresql" })
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work: File.join(dir, "work"), log: StringIO.new, env: ENV.to_h, glibc: nil,
        msys2: -> { msys2 })

      error = assert_raises(Fledge::GemError) { ruby.run([{ "gem" => gem.path, "build_args" => [] }]) }

      assert_equal "gem stubborn-1.0.0's extension did not compile for x64-mingw-ucrt; the compiler's output is above\n", error.message.lines.first
      assert_includes error.message, "asks for MSYS2's mingw-w64-ucrt-x86_64-postgresql, which isn't installed."
    end
  end

  # A build that fails says so, and what the runtime's Ruby printed is on
  # the log.
  def test_a_build_that_fails_says_so_after_the_rubys_own_output
    Dir.mktmpdir do |dir|
      platform, runtimes = runtime_with_a_ruby(dir)
      log = StringIO.new
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes:, work: File.join(dir, "work"), log:, env: ENV.to_h, glibc: nil)

      error = assert_raises(Fledge::Error) { ruby.run([], source: "puts \"mkmf gave up\"\nexit 1\n") }

      assert_equal "a gem's extension did not compile for #{platform}; the compiler's output is above", error.message
      assert_equal "mkmf gave up\n", log.string
    end
  end

  # Gems compile for the oldest macOS the app runs on.
  def test_gems_compile_for_the_macos_the_app_needs
    mac = Fledge::Platform.find("arm64-darwin")
    targets = [mac, mac.needing_macos("27.0")].map do |platform|
      ruby = Fledge::NativeBuild::RuntimeRuby.new(platform:, runtimes: Fledge::Runtimes.new, work: "/work", log: StringIO.new, env: {})
      ruby.env.fetch("MACOSX_DEPLOYMENT_TARGET")
    end

    assert_equal %w[26.0 27.0], targets
  end
end
