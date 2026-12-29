# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/fledge_folder"
require "bundler"
require "open3"

# A Mac app that ships libraries from the developer's computer
# (Fledge::ShippedLibraries). test/fixtures/shipped_libraries's gem links
# libgreet, which needs libpunct; the test builds both with Xcode's clang
# into a folder of their own, as a package manager installs them:
# libgreet named by its absolute path, as Homebrew names its libraries,
# with an absolute run path to libpunct, which names itself by
# <tt>@rpath</tt>, as conda-forge's do. It shows the premise, the gem
# loading both under <tt>bundle exec</tt> with that folder present; the
# refusal without the setting, and with libpunct left out of it; and the
# app, built with both listed, loading its copies with the folder gone,
# from a terminal, as Finder starts it, from an app built --from it and
# signed ad hoc with the hardened runtime, and sealed in its disk image.
#
# It needs a Mac, Xcode's command line tools, and the runtime that
# BuiltAppTest needs (FLEDGE_RUNTIME_DIR, or tmp/runtime).
class ShippedLibrariesIntegrationTest < Minitest::Test
  FIXTURE = File.expand_path("../fixtures/shipped_libraries", __dir__)
  EXE = File.expand_path("../../exe/fledge", __dir__)
  LIB = File.expand_path("../../lib", __dir__)
  NAME = "Shipped Libraries Probe"
  LINE = "greet: hello from libgreet, by way of libpunct!\n"
  # How long an app that open started has to write its report: a loaded
  # computer is slow to start an app.
  REPORT_SECONDS = 120

  def setup
    skip "only a Mac app ships libraries from its computer" unless RUBY_PLATFORM.include?("darwin")
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    return if File.file?(File.join(@runtimes, Fledge::Runtimes.file_name(@platform)))

    message = "no #{Fledge::Runtimes.file_name(@platform)} in #{@runtimes}; run bundle exec rake runtime"
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_a_mac_app_ships_the_libraries_its_project_lists_and_loads_them_wherever_it_is
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "prefix")
      install_libraries(prefix)
      project = File.join(dir, "project")
      FileUtils.cp_r(FIXTURE, project)
      env = { "CPATH" => File.join(prefix, "include"), "LIBRARY_PATH" => File.join(prefix, "lib") }

      assert_equal LINE, under_bundle_exec(project, env, File.join(dir, "ext")), "the premise: the gem loads both libraries from the folder"

      listed = File.read(File.join(project, "fledge.kdl"))
      File.write(File.join(project, "fledge.kdl"), listed.sub(/^accept-additional-license-obligations \{\n.*\n\}\n/, ""))
      _, err, status = build(project, File.join(dir, "refused"), env)
      assert_equal 1, status.exitstatus
      assert_includes err, "needs #{prefix}/lib/libgreet.1.dylib, which neither darwin"
      assert_includes err, "list it in fledge.kdl as accept-additional-license-obligations { libraries \"libgreet.1.dylib\" }"

      File.write(File.join(project, "fledge.kdl"), listed.sub("\"libgreet.1.dylib\" \"libpunct.1.dylib\"", "\"libgreet.1.dylib\""))
      _, err, status = build(project, File.join(dir, "refused"), env)
      assert_equal 1, status.exitstatus
      assert_includes err, "libgreet.1.dylib, which the app ships from #{File.realpath(prefix)}/lib/libgreet.1.dylib, needs " \
        "@rpath/libpunct.1.dylib, which is #{File.realpath(prefix)}/lib/libpunct.1.dylib on this computer"
      assert_includes err, "accept-additional-license-obligations { libraries \"libgreet.1.dylib\" \"libpunct.1.dylib\" }"

      File.write(File.join(project, "fledge.kdl"), listed)
      out_dir = File.join(dir, "dist")
      _, err, status = build(project, out_dir, env)
      assert_predicate status, :success?, err
      assert_includes err, "  libraries: libgreet.1.dylib from #{File.realpath(prefix)}/lib/libgreet.1.dylib and libpunct.1.dylib from #{File.realpath(prefix)}/lib/libpunct.1.dylib; their licenses are yours to check\n"
      assert_path_exists File.join(out_dir, "#{NAME}-#{@platform}.dmg")

      FileUtils.mv(prefix, "#{prefix}-gone")
      bundle = File.join(dir, "elsewhere", "#{NAME}.app")
      FileUtils.mkdir_p(File.dirname(bundle))
      FileUtils.cp_r(File.join(out_dir, "#{NAME}-#{@platform}", "#{NAME}.app"), bundle)
      resources = File.join(bundle, "Contents", "Resources")
      assert_equal ["libgreet.1.dylib", "libpunct.1.dylib"], Dir.children(File.join(resources, Fledge::ShippedLibraries::FOLDER)).sort
      Dir.children(File.join(resources, Fledge::ShippedLibraries::FOLDER)).each do |name|
        commands, = Open3.capture2("otool", "-l", File.join(resources, Fledge::ShippedLibraries::FOLDER, name))
        refute_includes commands, "LC_RPATH", "#{name} went to the app with a run path of the computer that built it"
      end
      _, verify, status = Open3.capture3("codesign", "--verify", "--deep", "--strict", bundle)
      assert_predicate status, :success?, verify

      assert_equal [LINE, "", 0], run_app(File.join(bundle, "Contents", "MacOS", NAME)), "from a terminal, with the libraries' folder gone"
      assert_equal LINE, opened(bundle, File.join(dir, "opened.txt")), "as Finder starts it"

      assert_equal LINE, built_from(bundle, dir), "an app built --from it, signed ad hoc with the hardened runtime"
    end
  end

  # A person who builds with the Fledge in an app has neither the libraries
  # nor a compiler: the app has the gem, compiled, and both libraries.
  def test_the_fledge_in_an_app_takes_the_apps_libraries_for_another
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      prefix = File.join(dir, "prefix")
      install_libraries(prefix)
      engine, game = %w[Engine Game].map do |name|
        File.join(dir, name).tap do |project|
          FileUtils.cp_r(FIXTURE, project)
          config = File.join(project, "fledge.kdl")
          File.write(config, File.read(config).sub(NAME, name).sub("installers dmg", "installers"))
        end
      end
      File.write(File.join(engine, "fledge.kdl"), "build-tools #true\n", mode: "a")
      env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(dir, "cache") }
      status, err = FledgeFolder.build(dir, "--out", File.join(dir, "engines"), engine,
        env: env.merge("CPATH" => File.join(prefix, "include"), "LIBRARY_PATH" => File.join(prefix, "lib")))
      assert_equal 0, status, err
      FileUtils.rm_rf(prefix)

      resources = File.join(dir, "engines", "Engine-#{@platform}", "Engine.app", "Contents", "Resources")
      _, said, status = Open3.capture3(env.merge("PATH" => "/usr/bin:/bin", "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1"),
        File.join(resources, "tools", "fledge", "fledge"), "build", "--out", File.join(dir, "games"), game, unsetenv_others: true)

      assert_predicate status, :success?, said
      assert_includes said, "Using greet 1.0.0 from Engine, compiled earlier\n"
      assert_includes said, "libraries: libgreet.1.dylib from #{resources}/lib/shipped/libgreet.1.dylib and libpunct.1.dylib from #{resources}/lib/shipped/libpunct.1.dylib;"
      FileUtils.rm_rf(File.join(dir, "engines"))
      assert_equal [LINE, "", 0], run_app(File.join(dir, "games", "Game-#{@platform}", "Game.app", "Contents", "MacOS", "Game"))
    end
  end

  # Builds libpunct and libgreet into +prefix+, with their headers, for
  # the app's oldest macOS, as a package manager installs a library.
  def install_libraries(prefix)
    sources = File.join(FIXTURE, "libraries")
    lib = File.join(prefix, "lib")
    FileUtils.mkdir_p([lib, File.join(prefix, "include")])
    FileUtils.cp(File.join(sources, "greet.h"), File.join(prefix, "include"))
    floor = "-mmacosx-version-min=#{@platform.macos_minimum}"
    clang(floor, "-dynamiclib", "-install_name", "@rpath/libpunct.1.dylib", File.join(sources, "punct.c"), "-o", File.join(lib, "libpunct.1.dylib"))
    clang(floor, "-dynamiclib", "-install_name", File.join(lib, "libgreet.1.dylib"), "-Wl,-rpath,#{lib}", File.join(sources, "greet.c"),
      File.join(lib, "libpunct.1.dylib"), "-o", File.join(lib, "libgreet.1.dylib"))
    File.symlink("libgreet.1.dylib", File.join(lib, "libgreet.dylib"))
  end

  def clang(*)
    output, status = Open3.capture2e("xcrun", "clang", *)
    assert_predicate status, :success?, output
  end

  # What main.rb prints under bundle exec, with the gem's extension
  # compiled for this Ruby in +work+ and put where the gem requires it,
  # as a developer builds a path gem's extension.
  def under_bundle_exec(project, env, work)
    FileUtils.mkdir_p(work)
    extconf = File.join(project, "gems", "greet", "ext", "greet", "extconf.rb")
    Bundler.with_unbundled_env do
      output, status = Open3.capture2e(env, RbConfig.ruby, extconf, chdir: work)
      assert_predicate status, :success?, output
      output, status = Open3.capture2e(env, "make", chdir: work)
      assert_predicate status, :success?, output
      FileUtils.mkdir_p(File.join(project, "gems", "greet", "lib", "greet"))
      FileUtils.cp(File.join(work, "greet.bundle"), File.join(project, "gems", "greet", "lib", "greet", "greet.bundle"))
      out, err, status = Open3.capture3({ "BUNDLE_GEMFILE" => File.join(project, "Gemfile") }, RbConfig.ruby, "-rbundler/setup", "main.rb",
        chdir: project)
      assert_predicate status, :success?, err
      out
    end
  end

  def build(project, out_dir, env, *options)
    Open3.capture3(env.merge("FLEDGE_RUNTIME_DIR" => @runtimes), RbConfig.ruby, "-I", LIB, EXE, "build", *options, "-o", out_dir, project)
  end

  def run_app(program)
    out, err, status = Open3.capture3({}, [program, program], unsetenv_others: true, chdir: "/")
    [out, err, status.exitstatus]
  end

  # What the app at +bundle+ writes to +report+ when open starts it, as
  # Finder does, through Launch Services. The test waits for the report
  # and not for the app to end (open -W), since open -W fails with
  # "Unable to block on applications" when the app ends before open
  # starts to watch it, and this app did in 3 of 16 runs, with four
  # copies of this test running at once on a Mac.
  def opened(bundle, report)
    output, status = Open3.capture2e("open", "-n", bundle, "--args", report)
    assert_predicate status, :success?, output
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + REPORT_SECONDS
    sleep 0.05 until File.size?(report) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert File.size?(report), "the app wrote nothing to #{report} in #{REPORT_SECONDS} seconds"
    File.read(report)
  end

  # What a project with only a main.rb prints, built --from the app at
  # +bundle+, which takes its runtime and gems, shipped libraries and
  # all, and signed ad hoc as a Developer ID is, with the hardened
  # runtime.
  def built_from(bundle, dir)
    project = File.join(dir, "from")
    FileUtils.mkdir_p(project)
    FileUtils.cp(File.join(FIXTURE, "main.rb"), project)
    File.write(File.join(project, "fledge.kdl"), "name \"From Shipped\"\n")
    _, err, status = build(project, File.join(dir, "from-dist"), {}, "--from", bundle, "--sign", "-")
    assert_predicate status, :success?, err
    out, = run_app(File.join(dir, "from-dist", "From Shipped-#{@platform}", "From Shipped"))
    out
  end
end
