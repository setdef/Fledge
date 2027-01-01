# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/app_with_fledge"
require "fledge/gem_rewrite"

# What a build takes from the app that its Fledge is in (Fledge::AppAround),
# through real streams, on fake runtimes, which compile nothing: a gem that a
# build here compiles fails it.
class AppAroundTest < Minitest::Test
  include AppWithFledge

  GREET = "#{GEM_DIR}/gems/greet-1.0.0/lib/greet/greet.bundle".freeze

  # Where the app at +folder+ has its Fledge, as FledgeTool puts it there.
  def tool(folder)
    File.join(folder, "tools", "fledge", "app", "gems", "fledge-#{Fledge::VERSION}").tap { |path| FileUtils.mkdir_p(path) }
  end

  def around(folder) = { around: Fledge::AppAround.find(tool(folder)) }

  # Builds +root+ with the Fledge in +folder+, a Mac app, where the app's
  # vendor/fledge, which engine wrote, isn't.
  def build_in(folder, root, *, **) = build_with(around(folder), root, *, **)

  # What a build of +root+ in +folder+ says before it starts a compiler, which
  # is the Ruby that the fake runtime lacks.
  def compiled_in(folder, root)
    assert_raises(Errno::ENOENT) { build_in(folder, root) }
    @said.string
  end

  def test_fledge_finds_the_app_that_it_is_in_and_no_other_folder
    folder = engine(source("greet"))

    assert_instance_of Fledge::AppAround, Fledge::AppAround.find(tool(folder))
    assert_instance_of Fledge::AppAround::None, Fledge::AppAround.find
    File.delete(File.join(folder, "fledge.cfg"))
    assert_instance_of Fledge::AppAround::None, Fledge::AppAround.find(tool(folder))
  end

  def test_a_gem_that_was_compiled_for_the_app_is_used_and_not_compiled
    greet = source("greet")
    folder = engine(greet)
    root = app("game", greet, FakeGem.build(@gems, "plain"))

    status, err = build_in(folder, root)

    assert_equal 0, status, err
    assert_includes err.lines, "Using greet 1.0.0 from Engine, compiled earlier\n"
    game = File.join(@dir, "dist/Game-arm64-darwin")
    assert_equal MACHO, File.binread(File.join(game, GREET))
    assert_equal MACHO, File.binread(File.join(game, GEM_DIR, "extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0/greet/greet.bundle"))
    refute_path_exists File.join(game, "tools")
  end

  # An app made by an app can make others, from what it has.
  def test_an_app_made_with_the_gem_gives_it_to_another
    greet = source("greet")
    folder = engine(greet)
    status, err = build_in(folder, app("second", greet, config: "build-tools #true\n"))
    assert_equal 0, status, err

    status, err = build_in(File.join(@dir, "dist/Second-arm64-darwin"), app("game", greet))

    assert_equal 0, status, err
    assert_includes err, "Using greet 1.0.0 from Second, compiled earlier\n"
  end

  def test_a_gem_kept_in_the_project_comes_before_the_apps
    greet = source("greet")
    folder = engine(greet)
    root = app("game", greet)
    Vendored.keep_for_mac(root, @runtimes, [greet], content: Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"], rpaths: %w[@loader_path/a /opt/b]))

    status, err = build_in(folder, root)

    assert_equal 0, status, err
    assert_includes err, "Using greet 1.0.0 from vendor/fledge/arm64-darwin, compiled earlier\n"
    refute_includes err, "Engine"
    assert_equal ["@loader_path/a"], run_paths(File.join(@dir, "dist/Game-arm64-darwin", GREET))
  end

  # The person learns what differs before the compiler, which they may not
  # have, stops the build. +says+ is what the build says, of the project that
  # the block writes.
  def assert_compiled_since(says, version: "1.0.0")
    greet = source("greet")
    folder = engine(greet)

    why, compiling = compiled_in(folder, yield(greet)).lines.last(2)

    assert_equal "Engine's greet #{says}, so this build compiles greet #{version}\n", why
    assert_operator compiling, :start_with?, "Compiling greet #{version} for arm64-darwin with "
  end

  def test_another_version_of_a_gem_is_compiled
    assert_compiled_since("is version 1.0.0, and the app you are building has version 1.1.0", version: "1.1.0") { app("game", source("greet", "1.1.0")) }
  end

  def test_a_gem_of_other_files_is_compiled
    assert_compiled_since("was compiled from other files than greet 1.0.0 has now") { app("game", source("greet", files: { "ext/greet.c" => "int x;" })) }
  end

  def test_a_gem_for_an_app_that_needs_a_newer_macos_is_compiled
    assert_compiled_since("was compiled for macOS 26.0, and the app you are building needs macOS 27.0") do |greet|
      app("game", greet, config: "macos {\n    minimum-version \"27.0\"\n}\n")
    end
  end

  def test_a_gem_with_other_build_options_is_compiled
    assert_compiled_since("was compiled with other build options than Bundler's settings have for greet (build.greet)") do |greet|
      app("game", greet).tap do |root|
        FileUtils.mkdir_p(File.join(root, ".bundle"))
        File.write(File.join(root, ".bundle/config"), "BUNDLE_BUILD__GREET: \"--with-x\"\n")
      end
    end
  end

  def test_a_gem_that_the_app_lacks_is_compiled_beside_the_ones_it_has
    greet = source("greet")
    folder = engine(greet)

    err = compiled_in(folder, app("game", greet, source("other")))

    assert_includes err, "Using greet 1.0.0 from Engine, compiled earlier\n"
    assert_includes err, "Compiling other 1.0.0 for arm64-darwin with "
    refute_includes err, "Engine's"
  end

  # The Fledge in an app gives them to the apps that it makes, and the app's
  # program copies them into a project for Bundler.
  def test_an_app_that_makes_others_keeps_the_gem_files_and_one_that_it_makes_has_none
    rubys = %w[gems/rdoc-7.0.4/lib/rdoc.rb cache/rdoc-7.0.4.gem].map { |path| Fledge::Entry.file("#{GEM_DIR}/#{path}", "x") }
    FakeRuntime.write(@runtimes, Fledge::Platform.find("arm64-darwin"), extra: rubys)
    greet = source("greet")
    plain = FakeGem.build(@gems, "plain")
    folder = engine(greet, plain)

    assert_equal %w[greet-1.0.0.gem plain-1.0.0.gem rdoc-7.0.4.gem], Dir.children(File.join(folder, GEM_DIR, "cache")).sort
    assert_equal File.binread(plain.path), File.binread(File.join(folder, GEM_DIR, "cache", plain.file_name))

    status, err = build_in(folder, app("game", greet, plain))

    assert_equal 0, status, err
    assert_empty Dir.glob("**/*.gem", base: File.join(@dir, "dist/Game-arm64-darwin"))
  end

  # Changes the app's file of +gem+ at +folder+ as a build that signs does.
  def sign(folder, gem)
    Fledge::GemRewrite.new(File.join(folder, GEM_DIR, "cache", gem.file_name)).write({ "lib/swift.bundle" => "#{MACHO}signed" })
  end

  # The gem server is gone, and no compiler is there for greet, which depends
  # on swift, whose SHA-256 is part of what greet was compiled from.
  def test_a_gem_file_whose_code_the_apps_developer_signed_is_the_one_that_was_published
    swift = FakeGem.build(@gems, "swift", platform: "arm64-darwin", files: { "lib/swift.bundle" => MACHO })
    greet = source("greet", dependencies: { "swift" => ">= 0" })
    locking = { locked_dependencies: { greet.lock_name => ["swift (>= 0)"] } }
    root = app("engine", greet, swift, config: "build-tools #true\n", **locking)
    Vendored.keep_for_mac(root, @runtimes, [greet, swift], content: MACHO)
    status, err = build_with({}, root)
    assert_equal 0, status, err
    folder = File.join(@dir, "dist", ENGINE)
    sign(folder, swift)
    game = app("game", greet, swift, **locking)
    @routes.clear
    FileUtils.rm_rf(File.join(@dir, "cache"))

    # Where the Fledge in an app finds a file as it was published.
    FileUtils.mkdir_p(File.join(game, "vendor/cache"))
    FileUtils.cp(File.join(folder, GEM_DIR, "cache", greet.file_name), File.join(game, "vendor/cache"))
    status, err = build_in(folder, game)

    assert_equal 0, status, err
    assert_includes err, "Using swift-1.0.0-arm64-darwin.gem from Engine, whose developer signed the code in it\n"
    assert_includes err, "Using greet 1.0.0 from Engine, compiled earlier\n"
    assert_equal "#{MACHO}signed", File.binread(File.join(@dir, "dist/Game-arm64-darwin", GEM_DIR, "gems/swift-1.0.0-arm64-darwin/lib/swift.bundle"))
  end

  def test_an_app_gives_no_file_for_a_gem_that_it_has_with_another_sha_256_or_lacks
    plain = FakeGem.build(@gems, "plain")
    around = Fledge::AppAround.find(tool(engine(plain)))
    gem = Fledge::LockedGem.new(name: "plain", version: "1.0.0", platform: "ruby", remote: @server.url("/"), sha256: plain.sha256, credentials: nil)

    assert_equal File.binread(plain.path), File.binread(around.gem_file(gem))
    assert_nil around.gem_file(gem.with(sha256: "0" * 64))
    assert_nil around.gem_file(gem.with(name: "other"))
    assert_nil Fledge::AppAround::None.new.gem_file(gem)
    File.delete(File.join(@dir, "dist", ENGINE, "app/Gemfile.lock"))
    assert_nil Fledge::AppAround.find(tool(File.join(@dir, "dist", ENGINE))).gem_file(gem)
  end

  # The app is somebody's folder: what it says of a gem is input.
  def test_a_damaged_app_has_no_gem_to_give
    greet = source("greet")
    folder = engine(greet)
    root = app("game", greet)
    File.delete(File.join(folder, GREET))
    assert_includes compiled_in(folder, root), "Engine's greet lacks lib/greet/greet.bundle, which a build left there, so this build compiles greet 1.0.0\n"

    File.write(File.join(folder, "tools/fledge/gems/greet.json"), "{")
    assert_includes compiled_in(folder, root), "Engine's greet is damaged, so this build compiles greet 1.0.0\n"
  end

  # Somebody can put another file where the app had the one that its build
  # judged.
  def test_what_the_app_has_is_judged_as_what_a_build_compiles
    greet = source("greet")
    folder = engine(greet)
    root = app("game", greet)

    {
Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]) => "needs @rpath/libffi.dylib, which neither darwin, nor Fledge's runtime",
Binaries.macho(minos: "27.0") => "needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 and later",
}.each do |content, problem|
      File.binwrite(File.join(folder, GREET), content)
      status, err = build_in(folder, root)

      assert_equal 1, status
      assert_includes err, "greet 1.0.0's lib/greet/greet.bundle #{problem}"
    end

    File.binwrite(File.join(folder, GREET), Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"], rpaths: %w[@loader_path/a /opt/b]))
    status, err = build_in(folder, root)
    assert_equal 0, status, err
    assert_equal ["@loader_path/a"], run_paths(File.join(@dir, "dist/Game-arm64-darwin", GREET))
  end

  def run_paths(file) = Fledge::Binary.parse({ "x" => File.binread(file) }).fetch("x").rpaths

  # An app for one system has nothing compiled for another.
  def test_a_build_for_another_platform_leaves_the_apps_gems
    greet = source("greet")
    folder = engine(greet)

    status, err = build_in(folder, app("game", greet), "--target", "aarch64-linux", env: { "PATH" => "" })

    assert_equal 1, status
    refute_includes err, "Engine"
  end

  # The app gives the gem that the project's file is too old for, so the build
  # compiles nothing, and the file is still to be written again.
  def test_a_stale_kept_gem_is_not_said_to_be_compiled_when_the_app_gives_it
    greet = source("greet")
    folder = engine(greet)
    root = app("game", greet)
    Vendored.keep_for_mac(root, @runtimes, [greet], content: MACHO, args: ["--stale"])

    status, err = build_in(folder, root)

    assert_equal 0, status, err
    assert_includes err, "Using greet 1.0.0 from Engine, compiled earlier\n"
    assert_includes err, "vendor/fledge/arm64-darwin/greet-1.0.0.tar.gz was compiled with other build options than Bundler's settings have for greet " \
      "(build.greet), so this build doesn't use it. Run fledge vendor to compile it once for every build\n"
  end

  def test_a_game_without_the_engines_minimum_version_compiles_its_gems
    greet = source("greet")
    root = app("engine", greet, config: "build-tools #true\nmacos {\n    minimum-version \"27.0\"\n}\n")
    Vendored.keep_for_mac(root, @runtimes, [greet], content: MACHO, macos: "27.0")
    status, err = build_with({}, root)
    assert_equal 0, status, err

    said = compiled_in(File.join(@dir, "dist", ENGINE), app("game", greet))

    assert_includes said, "was compiled for macOS 27.0, and the app you are building needs macOS 26.0, so this build compiles"
  end

  LIBRARY = "libraylib.600.dylib"
  SHIPS = "accept-additional-license-obligations {\n    libraries \"#{LIBRARY}\"\n}\n".freeze

  # Has each compiled file of greet in the app at +folder+ load a library that
  # the app ships, as fledge build leaves both.
  def ship_a_library(folder)
    shipped = File.join(folder, "lib/shipped", LIBRARY)
    FileUtils.mkdir_p(File.dirname(shipped))
    File.binwrite(shipped, Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"], install_name: "@rpath/#{LIBRARY}"))
    Dir.glob("#{GEM_DIR}/**/greet.bundle", base: folder).each do |path|
      to = Pathname("lib/shipped/#{LIBRARY}").relative_path_from(Pathname(File.dirname(path)))
      loading = Fledge::MachoEdit.change_needed(Binaries.macho(needed: %W[/usr/lib/libSystem.B.dylib @loader_path/#{LIBRARY}]),
        { "@loader_path/#{LIBRARY}" => "@loader_path/#{to}" }, name: path)
      File.binwrite(File.join(folder, path), loading)
    end
    shipped
  end

  # The person's Mac has no such library where a build would look for it.
  def test_a_library_that_the_app_ships_is_taken_from_it_when_the_project_asks
    greet = source("greet")
    folder = engine(greet)
    shipped = ship_a_library(folder)

    status, err = build_in(folder, app("game", greet, config: SHIPS))

    assert_equal 0, status, err
    assert_includes err, "libraries: #{LIBRARY} from #{File.realpath(shipped)}; its license is yours to check"
    game = File.join(@dir, "dist/Game-arm64-darwin")
    assert_equal File.binread(shipped), File.binread(File.join(game, "lib/shipped", LIBRARY))
    assert_equal File.binread(File.join(folder, GREET)), File.binread(File.join(game, GREET))
  end

  def test_a_library_that_the_app_ships_is_refused_when_the_project_does_not_ask
    greet = source("greet")
    folder = engine(greet)
    ship_a_library(folder)

    status, err = build_in(folder, app("game", greet))

    assert_equal 1, status
    assert_includes err, "accept-additional-license-obligations { libraries \"#{LIBRARY}\" }"
  end
end
