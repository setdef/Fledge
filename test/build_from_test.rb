# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/deb_reading"
require_relative "support/rpm_reading"
require_relative "support/build_from"
require_relative "support/fledge_folder"
require_relative "support/binaries"
require_relative "support/stand_in_seal"
require "open3"

# fledge build --from APP, through real streams: an app built
# by fledge build from a fake runtime, with gems from folders inside and
# outside its project, and a second project built from it.
# test/integration/build_from_tools_test.rb covers what the tools of a
# Mac or Windows add.
class BuildFromTest < Minitest::Test
  include DebReading
  include RpmReading

  OPTING_IN = Fledge::Config::AdditionalLicenseObligations.new(opt_in_components: true, libraries: nil, visual_c_runtime: nil)

  include BuildFromHelpers

  # The new app is the old one copied: the runtime and the gems Bundler
  # sets up stay, the project is the new one's, and Bundler gets the old
  # project's Gemfile, lockfile, settings, and the gems kept in its folder.
  def test_an_app_built_from_another_keeps_its_runtime_and_gems_and_runs_the_new_project
    from = built_player
    game

    (out, err, status), asked = copies_asked { build("--from", from, "game") }

    assert_equal [0, "", "#{absolute('dist/Game-x86_64-linux.tar.gz')}\n"], [status, err, out]
    folder = File.join(@dir, "dist", "Game-x86_64-linux")
    app = files(File.join(folder, "app"))
    assert_equal %w[
      .bundle
      .bundle/config
      Gemfile
      Gemfile.lock
      assets
      assets/level.txt
      fledge.kdl
      main.rb
      vendor
      vendor/cache
      vendor/cache/elsewhere
      vendor/cache/elsewhere/elsewhere.gemspec
      vendor/cache/elsewhere/lib
      vendor/cache/elsewhere/lib/elsewhere.rb
      vendor/greeter
      vendor/greeter/greeter.gemspec
      vendor/greeter/lib
      vendor/greeter/lib/greeter.rb
], app
    assert_equal File.read(File.join(from, "app", "Gemfile.lock")), File.read(File.join(folder, "app", "Gemfile.lock"))
    assert_equal File.read(File.join(from, "app", ".bundle", "config")), File.read(File.join(folder, "app", ".bundle", "config"))
    assert_equal "require \"greeter\"\nputs 'game'\n", File.read(File.join(folder, "app", "main.rb"))
    assert_equal files(from).reject { |path| path.start_with?("app/") || path == "Player" }.sort,
      files(folder).reject { |path| path.start_with?("app/") || path == "Game" }.sort
    assert_equal FakeRuntime::LAUNCHER, File.read(File.join(folder, "Game"))
    assert_equal [{ preserve: true }], asked.filter_map { |_, to, options| options if File.basename(to) == "Game" }, "the launcher keeps the runtime's mode"
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\n", File.read(File.join(folder, "fledge.cfg"))
    assert_path_exists File.join(@dir, "dist", "Game-x86_64-linux.tar.gz.sha256")
  end

  # A person may rename an app's folder, and a .deb installs it under its
  # identifier, lowercased, so fledge.cfg, not the folder's name, says
  # which file is the program.
  def test_an_app_in_a_folder_of_another_name_is_built_from
    built = built_player
    from = File.join(@dir, "com.example.player")
    File.rename(built, from)
    game

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    refute_path_exists File.join(@dir, "dist", "Game-x86_64-linux", "Player")
  end

  # An installed app, or a mounted AppImage, holds what its installer
  # added: a setup program's uninstaller, which in an app built from that
  # one would remove the old app's shortcuts and registry key; an MSIX
  # package's manifest, block map, signature, and images; and an
  # AppImage's AppRun and icon.
  def test_an_app_built_from_an_installed_one_holds_nothing_the_installer_added
    from = File.join(@dir, "installed")
    FileUtils.mkdir_p([File.join(from, "app"), File.join(from, "ruby"), File.join(from, "Assets"), File.join(from, "AppxMetadata")])
    %w[Player.exe uninstall.exe AppxManifest.xml AppxBlockMap.xml AppxSignature.p7x [Content_Types].xml AppRun .DirIcon com.example.Player.png]
      .each { |name| File.write(File.join(from, name), "MZ") }
    File.write(File.join(from, "fledge.cfg"),
      "# Written by fledge build #{Fledge::VERSION} for x64-mingw-ucrt: what this app's program runs.\n# Main program: Player\n" \
        "entry = main.rb\nidentifier = com.example.Player\n")
    built = Fledge::BuiltApp.at(from, platform: Fledge::Platform.find("x64-mingw-ucrt"), runtimes: Fledge::Runtimes.new)
    into = File.join(@dir, "into")

    built.copy_into(into, [])

    assert_equal ["ruby"], Dir.children(into)
  end

  def test_an_app_whose_fledge_cfg_names_no_main_program_is_refused
    from = built_player
    config = File.join(from, "fledge.cfg")
    File.write(config, File.readlines(config).grep_v(/\A# Main program:/).join)
    game

    _, err, status = build("--from", from, "game")

    assert_equal [1, "fledge build: --from #{from} is not an app fledge build wrote: its fledge.cfg names no main program\n"], [status, err]
  end

  # An app that builds from itself runs Fledge with no Gemfile of
  # Fledge's (issue 538), where Bundler has no root to find the gems from
  # folders by, but the old app's own.
  def test_an_app_with_gems_from_folders_is_built_from_where_no_gemfile_is
    from = built_player
    game

    out, err, status = without_a_gemfile { build("--from", from, "game") }

    assert_equal [0, "", "#{absolute('dist/Game-x86_64-linux.tar.gz')}\n"], [status, err, out]
    assert_path_exists File.join(@dir, "dist", "Game-x86_64-linux", "app", "vendor", "greeter", "lib", "greeter.rb")
  end

  # The new app's gems are the old one's, and so are the libraries they
  # load from a Linux distribution, which its launcher looks for.
  def test_the_system_libraries_the_gems_load_come_along
    from = built_player
    File.write(File.join(from, "fledge.cfg"), "system_libraries = libz.so.1\n", mode: "a")
    game

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\nsystem_libraries = libz.so.1\n", File.read(File.join(@dir, "dist", "Game-x86_64-linux", "fledge.cfg"))
  end

  # The typelibs the old app's gems load from a Linux distribution come
  # along, and the new project's program, which may load others through
  # the same gems, adds its own.
  def test_the_system_typelibs_the_gems_load_come_along_with_the_projects_own
    from = built_player
    File.write(File.join(from, "fledge.cfg"), "system_typelibs = GdkPixbuf-2.0 Gio-2.0\n", mode: "a")
    game("linux {\n    system-typelibs \"Gtk-4.0\" \"Gio-2.0\"\n}\n")

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\nsystem_typelibs = GdkPixbuf-2.0 Gio-2.0 Gtk-4.0\n",
      File.read(File.join(@dir, "dist", "Game-x86_64-linux", "fledge.cfg"))
  end

  # A compiled file needs the glibc it was compiled with, which may be
  # newer than the runtime's floor, and the build that compiled it reads
  # the app's files once and records the newest glibc any of them needs.
  # --from runs where there may be no binutils, so it reads that record,
  # not the files: the new app's .deb and .rpm depend on the same glibc, built
  # with a PATH that has no objdump.
  def test_the_glibc_the_gems_need_comes_along_into_the_packages_with_no_objdump_at_hand
    player
    File.binwrite(File.join(@dir, "player", "vendor", "greeter", "lib", "greeter.so"),
      Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]))
    _, err, status = build("-o", "players", "player")
    assert_equal 0, status
    assert_includes err, "greeter 1.0's lib/greeter.so needs glibc 2.34, so the app for x86_64-linux runs only on Linux with glibc 2.34 or newer"
    from = File.join(@dir, "players", "Player-x86_64-linux")
    game("kind windowed\ninstallers deb rpm\nidentifier \"com.example.Game\"\nlinux {\n    rpm-depends \"gtk4\"\n}\n")
    bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(bin)
    # GNU tar runs gzip to unpack a runtime.
    [tool("tar"), tool("gzip")].each { |path| File.symlink(path, File.join(bin, File.basename(path))) }
    assert(ENV.fetch("PATH").split(File::PATH_SEPARATOR).any? { |folder| File.executable?(File.join(folder, "objdump")) }, "the premise: objdump is at hand")
    path = ENV.fetch("PATH")

    begin
      ENV["PATH"] = bin
      _, err, status = build("--from", from, "game")
    ensure
      ENV["PATH"] = path
    end

    assert_equal [0, ""], [status, err]
    assert_equal "libc6 (>= 2.34)", field(File.join(@dir, "dist", "Game-x86_64-linux.deb"), "Depends")
    assert_equal ["glibc >= 2.34", "gtk4"], requires(File.join(@dir, "dist", "Game-x86_64-linux.rpm")).grep_v(/rpmlib/)
  end

  # The path of +name+ on PATH, which the test skips without.
  private def tool(name)
    found = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |folder| File.join(folder, name) }.find { |path| File.executable?(path) }
    return found if found

    skip "no #{name} on PATH"
  end

  # The new app's gems are the old one's, and so are the DLLs of
  # Microsoft's Visual C++ runtime they need and the app does not carry,
  # which its launcher looks for in System32.
  def test_the_visual_c_runtime_the_gems_need_comes_along
    from = built_player
    File.write(File.join(from, "fledge.cfg"), "visual_c_runtime = msvcp140.dll vcruntime140.dll\n", mode: "a")
    game

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\nvisual_c_runtime = msvcp140.dll vcruntime140.dll\n",
      File.read(File.join(@dir, "dist", "Game-x86_64-linux", "fledge.cfg"))
  end

  # The new app runs the old one's lockfile, and so the Bundler it names,
  # which the old app's gem folder holds.
  def test_the_bundler_the_lockfile_names_comes_along
    from = built_player
    File.write(File.join(from, "fledge.cfg"), "bundler = 4.0.19\n", mode: "a")
    game

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\nbundler = 4.0.19\n", File.read(File.join(@dir, "dist", "Game-x86_64-linux", "fledge.cfg"))
  end

  # Nothing of the old app's identity comes along: a windowed app's
  # desktop entry, icons, and the file types it defines are the new app's
  # alone.
  def test_the_new_app_has_its_own_identity_and_none_of_the_old_ones
    FakeRuntime.icons(player("kind windowed\nidentifier \"com.example.Player\"\ninstallers\nicon art\n" \
      "file-association \"Player save\" defines-type=#true {\n    extensions psave\n    mime-types \"application/x-player-save\"\n}\n"), "art")
    _, err, status = build("-o", "players", "player")
    assert_equal [0, ""], [status, err]
    from = File.join(@dir, "players", "Player-x86_64-linux")
    assert_path_exists File.join(from, "share/icons/hicolor/512x512/apps/com.example.Player.png")
    assert_path_exists File.join(from, "share/mime/packages/com.example.Player.xml")
    game("kind windowed\nidentifier \"com.example.Game\"\ninstallers\n")

    _, err, status = build("--from", from, "game")

    assert_equal [0, ""], [status, err]
    folder = File.join(@dir, "dist", "Game-x86_64-linux")
    refute_path_exists File.join(folder, "com.example.Player.desktop")
    refute_path_exists File.join(folder, "share")
    assert_includes File.read(File.join(folder, "com.example.Game.desktop")), "Name=Game\n"
    assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Game\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
      "entry = main.rb\ngemfile = Gemfile\nidentifier = com.example.Game\n", File.read(File.join(folder, "fledge.cfg"))
  end

  # An app built from another builds no gems: one that has its own is
  # built with fledge build, and nothing --from takes from the old app may
  # be replaced by the project's.
  def test_a_project_with_gems_or_files_the_old_app_provides_fails
    from = built_player
    {
      "Gemfile" => "--from builds no gems: build this project with fledge build",
      "gems.rb" => "--from builds no gems: build this project with fledge build",
      "game.gemspec" => "--from builds no gems: build this project with fledge build",
      "Gemfile.lock" => "#{File.join(@dir, 'game')} holds Gemfile.lock, which --from takes from #{from}. Remove it, or build with fledge build.",
      "vendor/greeter/x.rb" => "#{File.join(@dir, 'game')} holds vendor/greeter, which --from takes from #{from}. Remove it, or build with fledge build.",
    }.each do |file, message|
      root = game
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      File.write(File.join(root, file), file.end_with?(".gemspec") ? "Gem::Specification.new { |s| s.name = 'game' }\n" : "")
      File.write(File.join(root, "Gemfile"), "gemspec\n") if file.end_with?(".gemspec")

      out, err, status = build("--from", from, "game")

      assert_equal [1, "", "fledge build: #{message}\n"], [status, out, err], file
      FileUtils.rm_rf(root)
    end
  end

  # The old app's compiled files may need the macOS that the old app needs,
  # so the new one needs it too, or a newer one.
  def test_an_app_that_needs_a_newer_macos_is_built_from_only_by_one_that_needs_as_new
    mac = "arm64-darwin-25"
    from = built_player("macos { minimum-version \"27.0\" }\n", host: mac)
    game

    _, err, status = build("--from", from, "game", host: mac)

    refusal = "fledge build: --from #{from} needs macOS 27.0, as its compiled files may, and #{File.join(@dir, 'game', 'fledge.kdl')} has an app " \
      "that runs on an older one: write macos { minimum-version \"27.0\" } there, or build this project with fledge build.\n"
    assert_equal [1, refusal], [status, err]

    %w[27.0 28.0].each do |version|
      game("macos { minimum-version \"#{version}\" }\n")
      _, err, status = build("--from", from, "game", host: mac)

      assert_equal [0, ""], [status, err]
      assert_includes File.readlines(File.join(@dir, "dist/Game-arm64-darwin/fledge.cfg"), chomp: true), "macos_minimum = #{version}"
    end
  end

  def test_a_mac_app_built_from_another_has_the_projects_keys_in_its_info_plist
    mac = "arm64-darwin-25"
    windowed = "kind windowed\nidentifier \"com.example.App\"\ninstallers\n"

    StandInSeal.with do
      from = built_player(windowed, host: mac)
      File.write(File.join(game("#{windowed}macos { info-plist \"Info.plist\" }\n"), "Info.plist"), Fledge::PropertyList.dump({ "LSUIElement" => true }))

      _, err, status = build("--from", from, "game", host: mac)

      assert_equal [0, ""], [status, err]
    end
    plist = File.join(@dir, "dist/Game-arm64-darwin/Game.app/Contents/Info.plist")
    assert Fledge::PropertyList.read(File.binread(plist)).fetch("LSUIElement")
  end

  # program nodes, system-libraries, visual-c-runtime, libraries, opt-in-components,
  # ios, and android change the runtime or the gems.
  def test_fledge_kdl_nodes_that_change_the_runtime_or_gems_fail
    from = built_player
    {
      "program \"main.rb\"\n" => "program nodes",
      "linux {\n    system-libraries \"libz.so.1\"\n}\n" => "system-libraries",
      "windows {\n    visual-c-runtime central\n}\n" => "visual-c-runtime",
      "accept-additional-license-obligations { opt-in-components }\n" => "opt-in-components",
      "accept-additional-license-obligations {\n    libraries \"libSDL3.0.dylib\"\n}\n" => "libraries",
      "accept-additional-license-obligations { visual-c-runtime }\n" => "visual-c-runtime",
    }.each do |config, key|
      FileUtils.rm_rf(File.join(@dir, "game"))
      game(config)

      _, err, status = build("--from", from, "game")

      assert_equal [
        1,
        "fledge build: #{File.join(@dir, 'game', 'fledge.kdl')} has #{key}, which changes the runtime or the gems, " \
          "and --from keeps #{from}'s. Build this project with fledge build.\n",
], [status, err]
    end
  end

  # ADR 111: an app keeps the runtime it was built on, so --from refuses a
  # project that chooses the other one.
  def test_a_project_must_choose_the_runtime_the_old_app_was_built_on
    from = built_player
    config = File.join(from, "fledge.cfg")
    File.write(config, File.read(config).sub("\n", "\n# Built on its platform's opt-in runtime.\n"))
    game

    out, err, status = build("--from", from, "game")

    message = "fledge build: --from #{from} was built on x86_64-linux's opt-in runtime, which #{File.join(@dir, 'game', 'fledge.kdl')} " \
      "doesn't choose: write accept-additional-license-obligations { opt-in-components } there, or build this project with fledge build.\n"
    assert_equal [1, "", message], [status, out, err]

    app = Fledge::App.at(File.join(@dir, "game"))
    choosing = app.with(config: app.config.with(accept_additional_license_obligations: OPTING_IN))
    runtimes = Fledge::Runtimes.new(folder: @runtimes, cache_home: File.join(@dir, "cache"))
    assert Fledge::BuiltApp.at(from, platform: Fledge::Platform.find(LINUX), runtimes:).adopt(choosing).config.opt_in_components?

    built = Fledge::BuiltApp.at(built_player, platform: Fledge::Platform.find(LINUX), runtimes:)
    error = assert_raises(Fledge::Error) { built.adopt(choosing) }
    assert_equal "#{File.join(@dir, 'game', 'fledge.kdl')} has opt-in-components, which changes the runtime or the gems, and --from keeps " \
      "#{built_player}'s. Build this project with fledge build.", error.message
  end

  # An app built from one on the opt-in runtime keeps that runtime when
  # its project opts in, and the developer is told what it holds.
  def test_a_project_that_opts_in_is_built_from_an_app_on_the_opt_in_runtime
    from = built_player
    config = File.join(from, "fledge.cfg")
    File.write(config, File.read(config).sub("\n", "\n# Built on its platform's opt-in runtime.\n"))
    FileUtils.mkdir_p(File.join(from, "notices"))
    File.write(File.join(from, "notices", "sbom.spdx.json"), FakeRuntime.sbom("libxcrypt, which backs" => "LGPL-2.1-or-later").content)
    game("accept-additional-license-obligations { opt-in-components }\n")

    out, err, status = build("--from", from, "game")

    assert_equal [0, "#{absolute('dist/Game-x86_64-linux.tar.gz')}\n"], [status, out]
    assert_equal "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n  opt-in-components: x86_64-linux's opt-in runtime, with libxcrypt (LGPL-2.1-or-later), whose licenses and sources are in the app's notices folder\n", err
    built = File.join(@dir, "dist", "Game-x86_64-linux")
    assert_path_exists File.join(built, "notices", "sbom.spdx.json")
    assert_includes File.readlines(File.join(built, "fledge.cfg"), chomp: true), "# Built on its platform's opt-in runtime."
  end

  # The bill of materials of the runtime a new app keeps is the old
  # app's, in the notices folder a person may have deleted.
  def test_the_old_apps_bill_of_materials_is_read_from_its_notices
    from = built_player
    read = -> { Fledge::BuiltApp.at(from, platform: Fledge::Platform.find(LINUX), runtimes: Fledge::Runtimes.new(folder: @runtimes, cache_home: File.join(@dir, "cache"))).sbom }

    FileUtils.rm_rf(File.join(from, "notices"))
    error = assert_raises(Fledge::Error) { read.call }
    assert_equal "--from #{from} has no notices/sbom.spdx.json, which fledge build put in it. Build from an app that keeps its notices folder.", error.message

    FileUtils.mkdir_p(File.join(from, "notices"))
    File.write(File.join(from, "notices", "sbom.spdx.json"), FakeRuntime.sbom("libfuse, which mounts" => "LGPL-2.1-only").content)
    assert_equal ["libfuse (LGPL-2.1-only)"], read.call.opt_in_only.map(&:to_s)

    File.write(File.join(from, "notices", "sbom.spdx.json"), FakeRuntime.sbom_beside_outfits("libfuse, which mounts" => "LGPL-2.1-only").content)
    FileUtils.mkdir_p(File.join(from, "notices", "outfit"))
    File.write(File.join(from, "notices", "outfit", "sbom.spdx.json"), FakeRuntime.outfit_sbom("libxcrypt, which backs" => "LGPL-2.1-or-later").content)
    assert_equal ["libfuse (LGPL-2.1-only)", "libxcrypt (LGPL-2.1-or-later)"], read.call.opt_in_only.map(&:to_s), "with Outfit's bill, which the app's refers to"
  end

  # A Windows app built on the opt-in runtime takes its launchers from
  # that runtime, and from no other.
  def test_an_app_built_on_the_opt_in_runtime_takes_its_launchers_from_it
    windows = Fledge::Platform.find("x64-mingw-ucrt")
    from = File.join(@dir, "Player-x64-mingw-ucrt")
    FileUtils.mkdir_p(File.join(from, "app"))
    File.write(File.join(from, "Player.exe"), "MZ")
    File.write(File.join(from, "fledge.cfg"), "# Written by fledge build #{Fledge::VERSION} for x64-mingw-ucrt: what this app's program runs.\n# Main program: Player\n" \
      "# Built on its platform's opt-in runtime.\nentry = main.rb\n")
    app = Fledge::App.at(game)
    cache = File.join(@dir, "cache")
    built = Fledge::BuiltApp.at(from, platform: windows, runtimes: Fledge::Runtimes.new(folder: @runtimes, cache_home: cache))

    built.adopt(app.with(config: app.config.with(accept_additional_license_obligations: OPTING_IN)))
    error = assert_raises(Fledge::Error) { built.unpack(app_names: ["Game"], work: File.join(@dir, "work")) }
    assert_includes error.message, "put #{Fledge::Runtimes.kit_name(windows, opt_in: true)} and the archive of Outfit's ruby it names in FLEDGE_RUNTIME_DIR"
  end

  # An app whose own project is a gem (Gemfile's gemspec) has no project
  # to replace without taking its gem away.
  def test_an_app_whose_project_is_its_own_gem_cannot_be_built_from
    root = player
    File.write(File.join(root, "Gemfile.lock"), File.read(File.join(root, "Gemfile.lock")).sub("PATH\n  remote: vendor/greeter", "PATH\n  remote: ."))
    File.write(File.join(root, "Gemfile"), "source \"https://rubygems.org\"\n\ngem \"greeter\", path: \".\"\ngem \"elsewhere\", path: \"../elsewhere\"\n")
    File.write(File.join(root, "greeter.gemspec"), File.read(File.join(root, "vendor", "greeter", "greeter.gemspec")))
    FileUtils.mkdir_p(File.join(root, "lib"))
    File.write(File.join(root, "lib", "greeter.rb"), "")
    _, err, status = build("-o", "players", "player")
    assert_equal [0, ""], [status, err]
    game

    _, err, status = without_a_gemfile { build("--from", "players/Player-x86_64-linux", "game") }

    assert_equal [
      1,
      "fledge build: players/Player-x86_64-linux's Gemfile.lock takes greeter from its project's own folder, " \
        "which --from replaces. Build this project with fledge build.\n",
], [status, err]
  end

  # An APP that will not do is a failed build, status 1, as a missing
  # PATH is: the command line was well formed.
  def test_an_app_fledge_did_not_build_or_built_elsewhere_fails_the_build
    from = built_player
    game
    other = File.join(@dir, "other")
    FileUtils.mkdir_p(other)
    no_program = File.join(@dir, "no program")
    FileUtils.mkdir_p(no_program)
    config = File.join(from, "fledge.cfg")
    text = File.read(config)
    File.write(File.join(no_program, "fledge.cfg"), text)
    {
      ["--from", "nowhere", "game"] => "--from nowhere is not a folder. Give it the folder of an app fledge build wrote, such as dist/NAME-PLATFORM.",
      ["--from", "other", "game"] => "--from other is not an app fledge build wrote: it has no fledge.cfg",
      ["--from", "no program", "game"] => "--from no program is not an app fledge build wrote: it has no program Player",
      ["--from", from, "game", { host: "aarch64-linux" }] => "--from #{from} is an app for x86_64-linux, and this computer builds for " \
        "aarch64-linux. Build from an app for this computer.",
    }.each do |argv, message|
      options = argv.last.is_a?(Hash) ? argv.pop : {}
      _, err, status = build(*argv, **options)
      assert_equal [1, "fledge build: #{message}\n"], [status, err], argv.inspect
    end

    File.write(config, text.sub("fledge build #{Fledge::VERSION} ", "fledge build 0.4.0 "))
    _, err, status = build("--from=#{from}", "game")
    assert_equal [
      1,
      "fledge build: --from #{from} was built by Fledge 0.4.0, and this is Fledge #{Fledge::VERSION}. " \
        "Build from an app this Fledge built.\n",
], [status, err]

    File.write(config, text.sub(/^# Needs glibc .*\n/, ""))
    _, err, status = build("--from", from, "game")
    assert_equal [
      1,
      "fledge build: --from #{from} was built by an earlier Fledge, which did not record the glibc its compiled files need. " \
        "Build from an app this Fledge built.\n",
], [status, err]

    File.write(config, text.sub("fledge build #{Fledge::VERSION} for x86_64-linux", "fledge build"))
    _, err, status = build("--from", from, "game")
    assert_equal [
      1,
      "fledge build: --from #{from} was built by an earlier Fledge, and this is Fledge #{Fledge::VERSION}. " \
        "Build from an app this Fledge built.\n",
], [status, err]
  end

  # A platform with no glibc floor, such as musl Linux, has no glibc for
  # fledge build to record, so --from reads such an app without one.
  def test_an_app_for_a_linux_without_a_glibc_floor_is_read_without_a_glibc_record
    musl = Fledge::Platform.new(name: "x86_64-linux-musl")
    from = File.join(@dir, "Player-#{musl}")
    FileUtils.mkdir_p(from)
    File.write(File.join(from, "Player"), "")
    File.write(File.join(from, Fledge::Assembly::CONFIG), "# Written by fledge build #{Fledge::VERSION} for #{musl}: what this app's program runs.\n# Main program: Player\n")

    assert_equal from, Fledge::BuiltApp.at(from, platform: musl, runtimes: Fledge::Runtimes.new).path
  end

  # A windowed Mac app is taken by the folder fledge build wrote, by its
  # bundle, or, as the app's program finds it, by the folder inside the
  # bundle that holds the app folder (issue 538).
  def test_a_mac_bundle_is_taken_by_any_of_the_folders_that_lead_to_its_app
    platform = Fledge::Platform.find("arm64-darwin")
    folder = File.join(@dir, "Player-#{platform}")
    bundle = File.join(folder, "Player.app")
    resources = File.join(bundle, "Contents", "Resources")
    FileUtils.mkdir_p([File.join(resources, "app"), File.join(bundle, "Contents", "MacOS")])
    File.write(File.join(bundle, "Contents", "MacOS", "Player"), "")
    File.write(File.join(resources, "app", "Gemfile"), "")
    File.write(File.join(resources, "app", "Gemfile.lock"), "")
    File.write(File.join(resources, "fledge.cfg"),
      "# Written by fledge build #{Fledge::VERSION} for #{platform}: what this app's program runs.\n# Main program: Player\nentry = main.rb\ngemfile = Gemfile\n")

    taken = [folder, bundle, resources].map { |from| Fledge::BuiltApp.at(from, platform:, runtimes: Fledge::Runtimes.new).files.map(&:path) }

    assert_equal [%w[app/Gemfile app/Gemfile.lock]] * 3, taken
  end

  # A --from with no APP, or for a phone, is the command line's own
  # mistake: status 2.
  def test_a_from_with_no_value_or_for_a_phone_is_a_usage_error
    from = built_player
    error = assert_raises(Fledge::UsageError) { Fledge::CLI::CommandLine.values_of(["ios", "project"], ["--from", from, "game"]) }
    assert_equal "--from builds this computer's app from one fledge built; a phone's project is written from its project alone", error.message
    {
      ["--from"] => "--from needs an APP",
      ["--from="] => "--from needs an APP",
    }.each do |argv, message|
      error = assert_raises(Fledge::UsageError, argv.inspect) { build(*argv) }
      assert_equal message, error.message, argv.inspect
    end
  end

  # build-tools: the app carries the runtime's tools, and
  # --from takes them from it when no runtime is at hand. The new app
  # keeps them only when its own fledge.kdl asks for them too; an app
  # that does not ask carries none.
  def test_an_app_with_build_tools_carries_them_and_is_built_from_with_no_runtime
    FakeRuntime.write(@runtimes, Fledge::Platform.find(LINUX), extra: [Fledge::Entry.file("tools/appimage-runtime", "AppImage runtime", mode: 0o755)])
    refute_path_exists File.join(built_player, "tools")
    FileUtils.rm_rf(File.join(@dir, "player"))
    fledge = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir))
    from = built_player("build-tools #true\n", fledge:)
    assert_equal %w[appimage-runtime fledge], Dir.children(File.join(from, "tools")).sort
    game

    _, err, status = build("--from", from, "game", env: no_runtime, fledge:)

    assert_equal [0, ""], [status, err]
    folder = File.join(@dir, "dist", "Game-x86_64-linux")
    refute_path_exists File.join(folder, "tools")
    assert_equal FakeRuntime::LAUNCHER, File.read(File.join(folder, "Game"))
    File.write(File.join(@dir, "game", "fledge.kdl"), "name Game\nbuild-tools #true\n")

    (_, err, status), asked = copies_asked { build("--from", from, "game", env: no_runtime, fledge:) }

    assert_equal [0, ""], [status, err]
    assert_equal "AppImage runtime", File.read(File.join(folder, "tools", "appimage-runtime"))
    assert_equal [{ preserve: true }], asked.filter_map { |source, _, options| options if File.basename(source) == "appimage-runtime" }, "the tool keeps its mode"
  end

  # A program named as the tools folder would collide with it.
  def test_a_program_named_tools_collides_with_the_tools_it_carries
    player("build-tools #true\nname tools\n")
    _, err, status = build("-o", "players", "player", fledge: Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir)))
    assert_equal [1, "fledge build: an app named tools would collide with the tools it carries. Give it another name.\n"], [status, err]
  end

  # Windows' programs carry their app's identity in their resources, so
  # a Windows app built from another takes fresh launchers
  # from the runtime, which no app holds yet, and downloads nothing.
  def test_on_windows_the_runtime_must_be_on_this_computer
    from = File.join(@dir, "Player-x64-mingw-ucrt")
    FileUtils.mkdir_p(File.join(from, "app"))
    File.write(File.join(from, "Player.exe"), "MZ")
    File.write(File.join(from, "fledge.cfg"),
      "# Written by fledge build #{Fledge::VERSION} for x64-mingw-ucrt: what this app's program runs.\n# Main program: Player\nentry = main.rb\n")
    game
    cache = File.join(@dir, "cache")

    out, err, status = build("--from", from, "game", host: "x64-mingw-ucrt", env: { "XDG_CACHE_HOME" => cache })

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: --from takes a Windows app's launchers from the tools folder of an app built with build-tools #true, " \
      "which #{from} has not, or else from Fledge #{Fledge::VERSION}'s runtime for x64-mingw-ucrt, which this computer has not: " \
      "put #{Fledge::Runtimes.kit_name(Fledge::Platform.find('x64-mingw-ucrt'))} and the archive of Outfit's ruby it names in FLEDGE_RUNTIME_DIR, " \
      "or build once without --from.\n", err
    refute_path_exists File.join(@dir, "dist", "Game-x64-mingw-ucrt")
  end

  # A tools folder that lacks a launcher of either kind gives a Windows
  # app none, so they come from the runtime.
  def test_on_windows_tools_without_both_launchers_give_none
    from = File.join(@dir, "Player-x64-mingw-ucrt")
    FileUtils.mkdir_p([File.join(from, "app"), File.join(from, "tools")])
    File.write(File.join(from, "Player.exe"), "MZ")
    File.write(File.join(from, "tools", "launcher.exe"), "MZ")
    File.write(File.join(from, "fledge.cfg"),
      "# Written by fledge build #{Fledge::VERSION} for x64-mingw-ucrt: what this app's program runs.\n# Main program: Player\nentry = main.rb\n")
    game

    _, err, status = build("--from", from, "game", host: "x64-mingw-ucrt", env: no_runtime)

    assert_equal 1, status
    assert_includes err, "--from takes a Windows app's launchers from the tools folder of an app built with build-tools #true"
  end

  # ADR 111: build-tools puts NSIS in an app only when its project chose
  # opt-in-components, since NSIS's makensis holds LZMA's compressor, so
  # --from an app that lacks it writes no setup program, and says which
  # line would have put NSIS there.
  def test_from_an_app_whose_tools_have_no_nsis_writes_no_setup_program
    from = File.join(@dir, "Player-x64-mingw-ucrt")
    FileUtils.mkdir_p([File.join(from, "app"), File.join(from, "tools")])
    File.write(File.join(from, "Player.exe"), "MZ")
    File.write(File.join(from, "fledge.cfg"),
      "# Written by fledge build #{Fledge::VERSION} for x64-mingw-ucrt: what this app's program runs.\n# Main program: Player\nentry = main.rb\n")
    game("kind windowed\nidentifier \"com.example.Game\"\n")
    env = { "XDG_CACHE_HOME" => File.join(@dir, "cache") }

    out, err, status = build("--from", from, "game", host: "x64-mingw-ucrt", env:)

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: --from #{from} can't write a setup program: its tools folder has no NSIS, which build-tools puts in an app only when the project " \
      "that built it chose opt-in-components, since NSIS's makensis holds LZMA's compressor, under the CPL-1.0. " \
      "To have --from write one, build #{from} with accept-additional-license-obligations { opt-in-components } in its fledge.kdl, " \
      "or leave nsis out of installers in #{File.join(@dir, 'game', 'fledge.kdl')}.\n", err

    FileUtils.mkdir_p(File.join(from, "tools", "nsis", "Bin"))
    File.write(File.join(from, "tools", "nsis", "Bin", "makensis.exe"), "MZ")
    _, err, = build("--from", from, "game", host: "x64-mingw-ucrt", env:)
    refute_includes err, "can't write a setup program"
  end
end
