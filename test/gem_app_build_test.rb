# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gem_app_build"
require "open3"

# fledge build for a gem-shaped app, through real streams: real
# .gem files, built by RubyGems, served by a real HTTP server at the
# lockfile's remote, into fake runtimes.
class GemAppBuildTest < Minitest::Test
  include GemAppBuild

  def test_the_locked_gems_ship_for_each_platform_beside_the_runtimes_own
    root, linux, = locked_gems_project

    out, err, status = build(File.join(root, "exe/my_app"))
    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    assert_the_locked_gems_ship("dist/MyApp-x86_64-linux", "lib/ruby/gems/4.1.0+5", linux)
    assert_equal 1, err.scan("Downloading native-1.0.0-x86_64-linux-gnu.gem from #{@server.url('/')}").size
    assert_equal 1, @server.requests.count("/gems/foo-1.0.0.gem"), "a gem downloaded once is taken from the cache"
  end

  # Ruby bundles rdoc, whose RubyGems plugin has a loader in the gem
  # folder's plugins/ already, and irb, which Rails and many other
  # Gemfiles lock, asks for a newer rdoc. Gem::Installer#generate_plugins
  # writes the same loader name for it; the runtime's loader stays, and
  # the build still succeeds (Rooibos' own Gemfile locked such an rdoc).
  # A checking tool has no part in the program, so neither its gem nor
  # what it depends on ships, and the build says so once.
  def test_the_gems_of_other_groups_stay_out_and_the_build_says_which
    kept = FakeGem.build(@gems, "kept", "1.0.0")
    needed = FakeGem.build(@gems, "needed", "1.0.0")
    linter = FakeGem.build(@gems, "linter", "1.0.0", dependencies: { "needed" => ">= 0" })
    root = project(dependencies: { "kept" => ">= 0" }, locked: [kept, needed, linter], gemfile: "group :check do\n  gem \"linter\"\nend\n",
      lock_dependencies: ["linter"], locked_dependencies: { linter.lock_name => ["needed (>= 0)"] })

    out, err, status = build(File.join(root, "exe", "my_app"))

    assert_equal 0, status, err
    note = "Leaving out the gem group check. If the app needs it, run fledge bundle config set --local with check, and build again.\n"
    assert_equal [note], err.lines.grep(/gem group/), "#{out}#{err}"
    shipped = Dir.glob("dist/MyApp-x86_64-linux/lib/ruby/gems/*/gems/*", base: @dir).map { |path| File.basename(path) }
    assert_equal ["kept-1.0.0"], shipped
  end

  def test_a_locked_gem_with_a_plugin_the_runtime_already_has_a_loader_for_ships_beside_it
    rdoc = FakeGem.build(@gems, "rdoc", "7.1.0", plugin: true)
    root = project(dependencies: { "rdoc" => ">= 0" }, locked: [rdoc])

    out, err, status = build(File.join(root, "exe/my_app"))

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    gems = File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5")
    assert_path_exists File.join(gems, "gems/rdoc-7.1.0/lib/rubygems_plugin.rb")
    assert_equal "require_relative '../gems/rdoc-7.0.4/lib/rubygems_plugin.rb'\n", File.read(File.join(gems, "plugins/rdoc_plugin.rb"))
  end

  # The Bundler a lockfile's BUNDLED WITH names, which bundle exec runs in
  # place of Ruby's own, ships installed beside the runtime's own
  # Bundler, from RubyGems.org (here through Bundler's mirror of it, the
  # loopback server), and fledge.cfg names it for the launcher. A
  # lockfile the runtime's own Bundler wrote ships none.
  def test_the_bundler_the_lockfile_names_ships_and_the_launcher_is_told_to_run_it
    runtime_bundler = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/default/bundler-4.0.20.gemspec", "# bundler\n")
    FakeRuntime.write(@runtimes, Fledge::Platform.find("x86_64-linux"), extra: [runtime_bundler])
    bundler = FakeGem.build(@gems, "bundler", "4.0.19", files: { "lib/bundler.rb" => "# bundler\n" }, executables: [])
    serve(bundler)
    root = project(dependencies: {}, locked: [], bundled_with: "4.0.19", bundler:)
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\nBUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/: \"#{@server.url('/')}\"\n")

    out, err, status = build(File.join(root, "exe/my_app"))

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    folder = File.join(@dir, "dist/MyApp-x86_64-linux")
    gems = File.join(folder, "lib/ruby/gems/4.1.0+5")
    assert_equal "# bundler\n", File.read(File.join(gems, "gems/bundler-4.0.19/lib/bundler.rb"))
    assert_equal "4.0.19", Gem::Specification.load(File.join(gems, "specifications/bundler-4.0.19.gemspec")).version.to_s
    assert_includes File.read(File.join(folder, "fledge.cfg")), "\ngemfile = Gemfile\nbundler = 4.0.19\n"

    File.write(File.join(root, "Gemfile.lock"), File.read(File.join(root, "Gemfile.lock")).sub("BUNDLED WITH\n  4.0.19", "BUNDLED WITH\n  4.0.20"))
    _, err, status = build(File.join(root, "exe/my_app"))
    assert_equal 0, status, err
    refute_includes File.read(File.join(folder, "fledge.cfg")), "bundler ="
    refute_path_exists File.join(gems, "gems/bundler-4.0.19")
  end

  def test_a_gem_the_lockfile_does_not_lock_for_the_platform_says_what_to_run
    native = FakeGem.build(@gems, "native", "1.0.0", platform: "x86_64-linux-gnu")
    root = project(dependencies: { "native" => ">= 0" }, locked: [native], platforms: %w[x86_64-linux arm64-darwin])

    _, err, status = build(root, host: "x64-mingw-ucrt")

    assert_equal 1, status
    assert_equal "fledge build: #{root}/Gemfile.lock locks no gems for x64-mingw-ucrt. Run fledge bundle lock --add-platform x64-mingw-ucrt, " \
      "then build again.\n", err
    _, err, = build(root, host: "arm64-darwin-23")
    assert_equal "fledge build: #{root}/Gemfile.lock locks no build of native for arm64-darwin, only for x86_64-linux-gnu. " \
      "If native has one, run fledge bundle lock --add-platform arm64-darwin, then build again.\n", err
    refute_path_exists File.join(@dir, "dist/MyApp-arm64-darwin")
  end

  # A precompiled build whose required_ruby_version excludes the
  # runtime's Ruby gives way to the gem's source build, as the built
  # app's Bundler would choose it, and when the source build excludes it
  # too, the build names the precompiled one, as Bundler would fail on it.
  def test_a_precompiled_build_for_another_ruby_gives_way_to_the_source_build
    precompiled = FakeGem.build(@gems, "lite", "1.0.0", platform: "x86_64-linux-gnu", required_ruby_version: "< 3.5")
    source = FakeGem.build(@gems, "lite", "1.0.0")
    root = project(dependencies: { "lite" => ">= 0" }, locked: [precompiled, source])

    out, err, status = build(root)

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    gems = File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5")
    assert_path_exists File.join(gems, "gems/lite-1.0.0/lib/lite.rb")
    refute_path_exists File.join(gems, "gems/lite-1.0.0-x86_64-linux-gnu")

    FileUtils.rm_rf([root, File.join(@dir, "dist"), File.join(@dir, "cache")])
    neither = FakeGem.build(File.join(@gems, "old"), "lite", "1.0.0", required_ruby_version: "< 3.5")
    root = project(dependencies: { "lite" => ">= 0" }, locked: [precompiled, neither])
    _, err, status = build(root)
    assert_equal 1, status
    assert_includes err, "lite 1.0.0 (x86_64-linux-gnu) needs Ruby < 3.5, and Fledge's runtime is Ruby 4.1.0. Run fledge bundle update lite, " \
      "so that Bundler locks a build of it that runs there, then build again."
  end

  # A gem the runtime carries at another version than the locked one is
  # built from the locked one, so when the build refuses it, it says first
  # how to lock the carried one.
  def test_a_refused_gem_that_the_runtime_carries_at_another_version_is_said_first_with_what_locks_it
    carried = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/fiddle-1.1.9.gemspec", "# fiddle\n")
    FakeRuntime.write(@runtimes, Fledge::Platform.find("x86_64-linux"), extra: [carried])
    old = FakeGem.build(@gems, "fiddle", "1.1.8", required_ruby_version: "< 3.5")
    root = project(dependencies: { "fiddle" => ">= 0" }, locked: [old])

    _, err, status = build(root)

    assert_equal 1, status
    lines = err.lines.map(&:chomp).grep_v(/\ADownloading /)
    assert_match(/\Afledge build: Fledge's Ruby carries fiddle at version 1\.1\.9, .* run fledge bundle update fiddle /, lines[0])
    assert_equal "fledge build: MyApp can't ship for x86_64-linux:", lines[1]
  end

  # Fledge refuses a gem only when it would not run where the app goes,
  # and names every such gem at once.
  def test_every_gem_that_would_not_run_is_named_with_what_to_do
    old = FakeGem.build(@gems, "old", "1.0.0", platform: "x86_64-linux-gnu", required_ruby_version: "< 3.5")
    unloadable = FakeGem.build(@gems, "unloadable", "1.0.0", platform: "x86_64-linux-gnu",
      files: { "lib/unloadable.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) })
    root = project(dependencies: { "old" => ">= 0", "unloadable" => ">= 0" }, locked: [old, unloadable])

    out, err, status = build(root)

    assert_equal [1, ""], [status, out]
    assert_equal [
      "fledge build: MyApp can't ship for x86_64-linux:",
      "fledge build:   old 1.0.0 (x86_64-linux-gnu) needs Ruby < 3.5, and Fledge's runtime is Ruby 4.1.0. Run fledge bundle update old, " \
        "so that Bundler locks a build of it that runs there, then build again.",
      "fledge build:   unloadable 1.0.0 (x86_64-linux-gnu)'s lib/unloadable.so needs libxml2.so.2, which neither linux, nor " \
        "Fledge's runtime, nor the gem itself, nor a gem it depends on provides, so the app could not load it on another computer. Build the gem so " \
        "that it carries the library, depends (add_dependency in its gemspec) on a gem that carries it, or links it statically, or, when every computer the app goes to has it from its Linux " \
        "distribution, list it in fledge.kdl as linux { system-libraries \"libxml2.so.2\" }.",
    ], err.lines.map(&:chomp).grep_v(/\ADownloading /)
    assert_empty Dir.glob(File.join(@dir, "dist", "*"))
  end

  # On a Mac, a gem that links a library from this computer, such as
  # Homebrew's SDL, is refused with the setting that carries it; with the
  # library listed, the build looks for it where dyld would, and refuses
  # one it does not find there, or one listed that nothing needs, both in
  # the same list as every other problem. test/integration/shipped_libraries_test.rb builds an
  # app that carries one.
  def test_a_mac_apps_gem_that_links_a_library_from_this_computer_is_refused_until_the_project_lists_it
    library = "@rpath/libffi.dylib"
    sdlish = FakeGem.build(@gems, "sdlish", "1.0.0", platform: "arm64-darwin",
      files: { "lib/sdlish.bundle" => Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib", library]) })
    root = project(dependencies: { "sdlish" => ">= 0" }, locked: [sdlish], platforms: %w[arm64-darwin])
    bundle = "lib/ruby/gems/4.1.0+5/gems/sdlish-1.0.0-arm64-darwin/lib/sdlish.bundle"

    _, err, status = build(root, host: "arm64-darwin-23")
    assert_equal 1, status
    assert_includes err, "sdlish 1.0.0 (arm64-darwin)'s lib/sdlish.bundle needs #{library}, which neither darwin, nor Fledge's runtime, " \
      "nor the gem itself, nor a gem it depends on provides, so the app could not load it on another computer. Build the gem so that it carries " \
      "the library, depends (add_dependency in its gemspec) on a gem that carries it, or links it statically, or, if you may distribute it, list it in fledge.kdl as accept-additional-license-obligations { " \
      "libraries \"libffi.dylib\" } to have the app ship it from this computer.\n"

    File.write(File.join(root, "fledge.kdl"), "accept-additional-license-obligations {\n    libraries \"libffi.dylib\" \"libunused.dylib\"\n}\n")
    out, err, status = build(root, host: "arm64-darwin-23")
    assert_equal [1, ""], [status, out]
    assert_equal [
      "fledge build: MyApp can't ship for arm64-darwin:",
      "fledge build:   #{bundle} needs #{library}, which fledge.kdl's accept-additional-license-obligations libraries has the app ship, but none of the run " \
        "paths dyld would search for it on this computer (it has none) leads to a file, so there is nothing to copy. Install it, or " \
        "build the gem so that it names the library where it is.",
      "fledge build:   fledge.kdl's accept-additional-license-obligations libraries lists libunused.dylib, which none of the gems' compiled files, nor the " \
        "libraries the app ships, needs. Remove it.",
    ], err.lines.map(&:chomp).grep_v(/\ADownloading /)
    assert_empty Dir.glob(File.join(@dir, "dist", "*"))
  end

  # A file that came compiled is held to the app's macOS as one the build
  # compiled is, since the app promises that macOS. A file for another
  # system never loads in the app.
  def test_a_mac_apps_precompiled_gem_that_needs_a_newer_macos_than_the_app_is_refused
    newer = FakeGem.build(@gems, "newer", "1.0.0", platform: "arm64-darwin", files: {
      "lib/newer.bundle" => Binaries.macho(minos: "27.0"),
      "lib/older.bundle" => Binaries.macho(minos: "15.0"),
      "lib/linux.so" => Binaries.elf(needed: ["libc.so.6"]),
      "lib/newer.rb" => "# newer\n",
    })
    root = project(dependencies: { "newer" => ">= 0" }, locked: [newer], platforms: %w[arm64-darwin])

    out, err, status = build(root, host: "arm64-darwin-23")

    assert_equal [1, ""], [status, out], err
    assert_equal [
      "fledge build: MyApp can't ship for arm64-darwin:",
      "fledge build:   newer 1.0.0 (arm64-darwin)'s lib/newer.bundle needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 and later. " \
        "To have the app need macOS 27.0, write macos { minimum-version \"27.0\" } in fledge.kdl. Otherwise, since the gem came with this " \
        "file, use a version of the gem whose file runs on macOS 26.0, or, for a gem published compiled, have Bundler compile it from its " \
        "source, with force_ruby_platform: true on its line in the Gemfile.",
    ], err.lines.map(&:chomp).grep_v(/\ADownloading /)

    File.write(File.join(root, "fledge.kdl"), "macos { minimum-version \"27.0\" }\n", mode: "a")
    _, err, status = build(root, host: "arm64-darwin-23")

    assert_equal 0, status, err
  end

  # A library that a gem's folder holds beside its gemspec's files, which a
  # compiled file of the gem loads, ships with the app, so it is held to the
  # app's macOS too.
  def test_a_mac_apps_library_in_a_gems_folder_that_needs_a_newer_macos_than_the_app_is_refused
    root = path_gem_project("raylib")
    gem_folder = File.join(@dir, "raylib")
    FileUtils.mkdir_p([File.join(gem_folder, "vendor"), File.join(gem_folder, "lib")])
    File.binwrite(File.join(gem_folder, "vendor", "raylib.bundle"),
      Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]))
    File.binwrite(File.join(gem_folder, "vendor", "libraylib.600.dylib"), Binaries.macho(minos: "27.0"))
    File.write(File.join(gem_folder, "lib", "raylib.rb"), "")
    File.write(File.join(gem_folder, "raylib.gemspec"),
      "Gem::Specification.new { |s| s.name = 'raylib'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/raylib.rb', 'vendor/raylib.bundle'] }\n")

    _, err, status = build(root, host: "arm64-darwin-23")

    assert_equal 1, status, err
    assert_includes err, "raylib 1.0's vendor/libraylib.600.dylib needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 and later."
  end

  # A Mac gem's bundle that a Rakefile or cargo linked can list the run
  # paths of its builder's computer, and @executable_path, which leads
  # from whichever program loads it. The app ships the bundle with only
  # the run paths relative to it, and refuses a gem whose library only a
  # run path that went could reach, saying so.
  def test_a_mac_apps_gem_ships_only_run_paths_relative_to_its_files_and_is_refused_when_a_removed_one_was_its_way_to_a_library
    skip "links its Mach-O files with Xcode's clang, which only a Mac has" unless RUBY_PLATFORM.include?("darwin")
    dylib = clang("libfoo.dylib", "-dynamiclib", "-install_name", "@rpath/libfoo.dylib")
    plain = clang("plain.bundle", "-bundle", "-Wl,-rpath,/opt/homebrew/lib", "-Wl,-rpath,@executable_path/../lib", "-Wl,-rpath,@loader_path/../ports")
    linked = clang("linked.bundle", "-bundle", "-Wl,-rpath,@executable_path/../vendor", File.join(@dir, "libfoo.dylib"))
    gem_dir = "lib/ruby/gems/4.1.0+5/gems/linky-1.0.0-arm64-darwin"
    plain_gem = FakeGem.build(@gems, "linky", "1.0.0", platform: "arm64-darwin", files: { "lib/plain.bundle" => plain })
    root = project(dependencies: { "linky" => ">= 0" }, locked: [plain_gem], platforms: %w[arm64-darwin])

    out, err, status = build(root, host: "arm64-darwin-23")

    assert_equal 0, status, err
    assert_includes out, "dist/MyApp-arm64-darwin"
    built = Dir.glob(File.join(@dir, "dist/**/#{gem_dir}/lib/plain.bundle")).first or flunk "no plain.bundle in the app"
    assert_equal ["@loader_path/../ports"], Fledge::Binary.parse({ "plain" => File.binread(built) }).fetch("plain").rpaths

    linked_gem = FakeGem.build(@gems, "linky", "1.0.1", platform: "arm64-darwin", files: { "lib/linked.bundle" => linked, "vendor/libfoo.dylib" => dylib })
    root = project(dependencies: { "linky" => ">= 0" }, locked: [linked_gem], platforms: %w[arm64-darwin])
    out, err, status = build(root, host: "arm64-darwin-23")
    assert_equal [1, ""], [status, out]
    assert_includes err, "linky 1.0.1 (arm64-darwin)'s lib/linked.bundle needs @rpath/libfoo.dylib, which the gem carries at vendor/libfoo.dylib"
    assert_includes err, "Fledge took @executable_path/../vendor out of its run paths"
  end

  # A bundle or dylib linked by Xcode's clang into @dir, with +flags+, and
  # its bytes.
  def clang(name, *flags)
    source = File.join(@dir, "#{name}.c")
    File.write(source, "void fixture_#{name.delete('.')}(void) {}\n")
    output, status = Open3.capture2e("clang", "-mmacosx-version-min=14.0", *flags, source, "-o", File.join(@dir, name))
    raise output unless status.success?

    File.binread(File.join(@dir, name))
  end

  # A gem for every platform may carry a library for each processor and
  # load the one for its own, as raylib-bindings does: each app's build
  # judges its own processor's file, and ships the other unjudged, as
  # bundle exec has it.
  def test_a_library_for_another_processor_ships_unjudged
    foreign = Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "aarch64")
    rayish = FakeGem.build(@gems, "rayish", "1.0.0",
      files: { "lib/libray.x86_64.so" => Binaries.elf(needed: %w[libc.so.6]), "lib/libray.aarch64.so" => foreign })
    root = project(dependencies: { "rayish" => ">= 0" }, locked: [rayish], platforms: %w[x86_64-linux aarch64-linux])

    out, err, status = build(root)

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    assert_equal foreign, File.binread(File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5/gems/rayish-1.0.0/lib/libray.aarch64.so"))
    _, err, status = build(root, host: "aarch64-linux")
    assert_equal 1, status
    assert_includes err, "rayish 1.0.0's lib/libray.aarch64.so needs libGLX.so.0"
  end

  # A gem may need a library the project lists as the Linux
  # distribution's, and the app's program is told to look for
  # it; a library listed that no gem needs from the system fails the
  # build, as a gem that needs one unlisted does.
  def test_a_library_listed_as_the_distributions_lets_a_gem_ship_on_linux
    wrapper = FakeGem.build(@gems, "wrapper", "1.0.0", platform: "x86_64-linux-gnu",
      files: { "lib/wrapper.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) })
    root = project(dependencies: { "wrapper" => ">= 0" }, locked: [wrapper])
    File.write(File.join(root, "fledge.kdl"), "linux {\n    system-libraries \"libxml2.so.2\"\n}\n")

    out, err, status = build(File.join(root, "exe/my_app"))
    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    assert_includes File.read(File.join(@dir, "dist/MyApp-x86_64-linux/fledge.cfg")), "\nsystem_libraries = libxml2.so.2\n"

    File.write(File.join(root, "fledge.kdl"), "linux {\n    system-libraries \"libxml2.so.2\" \"libgtk-3.so.0\"\n}\n")
    out, err, status = build(File.join(root, "exe/my_app"))
    assert_equal [1, ""], [status, out]
    assert_equal [
      "fledge build: MyApp can't ship for x86_64-linux:",
      "fledge build:   fledge.kdl's linux system-libraries lists libgtk-3.so.0, which none of the gems' compiled files needs beyond " \
        "what every Linux distribution, Fledge's runtime, and the gems themselves provide. Remove it.",
    ], err.lines.map(&:chomp).grep_v(/\ADownloading /)
  end

  # The build of a gem that takes a refused one's place may need what the
  # refused one doesn't, as one for musl needs of Alpine what every Linux with
  # glibc has. So a build that refuses a gem says nothing of an entry that no
  # file needs, whatever it refuses the gem for, and the build after that does.
  def test_an_entry_that_nothing_needs_is_refused_only_once_every_gem_is_accepted
    glibc = Binaries.elf(needed: %w[libc.so.6 libxml2.so.2])
    musl = Binaries.elf(needed: %w[libstdc++.so.6 libc.musl-x86_64.so.1])
    plain = { "lib/plain.so" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]) }
    linux = "linux {\n    system-libraries \"libstdc++.so.6\" \"libgtk-3.so.0\"\n}\n"
    mac = "accept-additional-license-obligations {\n    libraries \"libgtk-3.dylib\"\n}\n"
    {
      "built for glibc" => ["x86_64-linux-musl", "x86_64-linux", { files: { "lib/a.so" => glibc } }, { files: { "lib/a.so" => musl } }, linux],
      "for another Ruby" => ["x86_64-linux-musl", "x86_64-linux-musl", { files: { "lib/a.so" => musl }, required_ruby_version: "< 3.5" }, { files: { "lib/a.so" => musl } }, linux],
      "on a Mac" => ["arm64-darwin", "arm64-darwin", { files: plain, required_ruby_version: "< 3.5" }, { files: plain }, mac],
    }.each do |reason, (target, platform, refused, accepted, config)|
      entries = [refused, accepted].each_with_index.map do |gem, index|
        locked = FakeGem.build(@gems, "swapped", "1.0.#{index}", platform:, **gem)
        root = project(name: "app_#{reason.tr(' ', '_')}_#{index}", dependencies: { "swapped" => ">= 0" }, locked: [locked], platforms: [target])
        File.write(File.join(root, "fledge.kdl"), config)
        _, err, status = build(root, "--target", target, host: "arm64-darwin-23")
        [status, err.scan(/swapped \S+ .* (?:needs Ruby|of glibc)/).size, err.scan(/libraries lists (\S+), .* Remove it/).flatten]
      end

      assert_equal [[1, 1, []], [1, 0, [config[/libgtk-3\.\w+(?:\.0)?/]]]], entries, reason
    end
  end

  # A project has one list for both kinds of Linux. Every distribution with
  # glibc has libstdc++.so.6, and one with musl may lack it, so a project that
  # builds for both has to list it. On glibc the app is the one that a project
  # without the entry gets, and another library that nothing needs is refused.
  def test_a_listed_library_that_every_glibc_linux_has_lets_an_app_build_for_both_linuxes
    glibc = Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.24 CXXABI_1.3.11 GLIBC_2.2.5])
    musl = Binaries.elf(needed: %w[libstdc++.so.6 libc.musl-x86_64.so.1])
    gems = { "x86_64-linux-gnu" => glibc, "x86_64-linux-musl" => musl }.map do |platform, binary|
      FakeGem.build(@gems, "cplus", platform:, files: { "lib/cplus.so" => binary })
    end
    root = project(dependencies: { "cplus" => ">= 0" }, locked: gems)
    listing = -> (*libraries) { File.write(File.join(root, "fledge.kdl"), "linux {\n    system-libraries #{libraries.map(&:inspect).join(' ')}\n}\n") }
    listing.call("libstdc++.so.6")

    checked = %w[x86_64-linux x86_64-linux-musl].to_h do |target|
      _, err, status = build(root, "--target", target)
      assert_equal 0, status, err
      [target, File.read(File.join(@dir, "dist/MyApp-#{target}/fledge.cfg"))[/^system_libraries = (.*)$/, 1]]
    end
    assert_equal({ "x86_64-linux" => nil, "x86_64-linux-musl" => "libstdc++.so.6" }, checked)

    listing.call("libstdc++.so.6", "libgtk-3.so.0")
    _, err, status = build(root, "--target", "x86_64-linux")
    assert_equal [1, %w[libgtk-3.so.0]], [status, err.scan(/system-libraries lists (\S+),/).flatten]
  end

  # A gem's compiled file may load a library that a gem it depends on
  # carries, directly or through another gem, and not one of a gem that only
  # the app depends on. On Windows the build also warns, once, since the
  # app runs only when the DLL is loaded first.
  def test_a_library_that_a_gem_it_depends_on_carries_lets_a_gem_ship
    carried = {
"x86_64-linux" => [Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600"), Binaries.elf(needed: %w[libraylib.so.600 libc.so.6])],
"x64-mingw-ucrt" => [Binaries.pe(needed: %w[KERNEL32.dll]), Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll])],
}
    names = { "x86_64-linux" => "libraylib.so.600", "x64-mingw-ucrt" => "libgmp-10.dll" }
    between = FakeGem.build(@gems, "between", dependencies: { "core" => ">= 0" })
    gems = carried.flat_map do |platform, (library, needing)|
      [
        FakeGem.build(@gems, "core", platform:, files: { "lib/#{names.fetch(platform)}" => library }),
        FakeGem.build(@gems, "extra", platform:, files: { "lib/extra.so" => needing }, dependencies: { "between" => ">= 0" }),
        FakeGem.build(@gems, "outsider", platform:, files: { "lib/outsider.so" => needing }),
      ]
    end
    locked_dependencies = gems.select { |gem| gem.name == "extra" }.to_h { |gem| [gem.lock_name, ["between (>= 0)"]] }
      .merge(between.lock_name => ["core (>= 0)"])
    outcome = lambda do |names, target|
      root = project(name: "needs_#{names.join('_and_')}", dependencies: names.to_h { |name| [name, ">= 0"] }, locked: [between, *gems], locked_dependencies:)
      _, err, status = build(root, "--target", target)
      [status, err.scan(/(\w+) 1\.0\.0 \(\S+\)'s \S+ needs/).flatten, err.scan(/^fledge build: warning: .* (\S+ of \w+)\./).flatten]
    end

    assert_equal [0, [], []], outcome.call(%w[extra], "x86_64-linux")
    assert_equal [1, %w[outsider], []], outcome.call(%w[extra outsider], "x86_64-linux")
    assert_equal [0, [], ["libgmp-10.dll of core"]], outcome.call(%w[extra], "x64-mingw-ucrt")
    assert_equal [1, %w[outsider], []], outcome.call(%w[extra outsider], "x64-mingw-ucrt")
  end

  # The refusal of a library that doesn't count names the gem that has it,
  # which the refused one may depend on through another.
  def test_a_library_of_a_gem_it_depends_on_that_does_not_count_is_named_in_the_refusal
    core = FakeGem.build(@gems, "core", platform: "x86_64-linux", files: { "lib/libraylib.so.600" => Binaries.elf(needed: %w[libc.so.6]) })
    between = FakeGem.build(@gems, "between", dependencies: { "core" => ">= 0" })
    extra = FakeGem.build(@gems, "extra", platform: "x86_64-linux", dependencies: { "between" => ">= 0" },
      files: { "lib/extra.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.so.6]) })
    root = project(dependencies: { "extra" => ">= 0" }, locked: [core, between, extra],
      locked_dependencies: { extra.lock_name => ["between (>= 0)"], between.lock_name => ["core (>= 0)"] })

    _, err, status = build(root)

    assert_equal 1, status, err
    assert_includes err, " The gem depends on core 1.0.0 (x86_64-linux), but fledge doesn't accept its lib/libraylib.so.600 without a SONAME. " \
      "Or build core so that the library's SONAME is libraylib.so.600.\n"
  end

  # A path gem's compiled file may load a library from its folder that
  # its gemspec does not list, such as one a task of the gem's repository
  # built under tmp/. The app then carries what the file loads, as a
  # library no folder holds is refused.
  def test_a_library_in_a_path_gems_folder_provides_what_its_compiled_file_loads
    folder = File.join(@dir, "elsewhere")
    FileUtils.mkdir_p(File.join(folder, "lib"))
    write_gemspec(folder, files: ["lib/loads.so"])
    File.binwrite(File.join(folder, "lib/loads.so"), Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))
    root = path_gem_project("elsewhere")

    _, err, status = build(File.join(root, "exe/my_app"))
    assert_equal 1, status
    assert_includes err, "elsewhere 1.0's lib/loads.so needs libxml2.so.2"

    FileUtils.mkdir_p(File.join(folder, "tmp/lib"))
    File.binwrite(File.join(folder, "tmp/lib/libxml2.so.2"), Binaries.elf(needed: %w[libc.so.6]))

    out, err, status = build(File.join(root, "exe/my_app"))
    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
  end

  # Under bundle exec a path gem's Ruby can read any file of its folder,
  # so the app ships the folder: the sources it vendors, a library nothing
  # loads, the developer's notes. What a cleaner could take away without
  # the app noticing stays out: a CMake build tree, and the copies of a
  # library its compiled file loads, such as a dependency's build leaves
  # beside the one it installed where the file's run path leads.
  def test_a_path_gem_ships_its_folder_but_a_build_tree_and_the_copies_of_what_it_loads
    folder = File.join(@dir, "elsewhere")
    {
      "lib/elsewhere.rb" => "module Elsewhere; end\n",
      "lib/loads.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib"),
      "tmp/installdir/lib/libxml2.so.2.9.14" => Binaries.elf(needed: %w[libc.so.6], payload: "the library"),
      "tmp/libxml2/.libs/libxml2.so.2.9.14" => Binaries.elf(needed: %w[libc.so.6], payload: "a copy the build left"),
      "tmp/libxml2/build/CMakeCache.txt" => "CMAKE_HOME_DIRECTORY:INTERNAL=/elsewhere/tmp/libxml2\n",
      "tmp/libxml2/build/xmlreader.o" => "an object",
      "tmp/lib/libother.so.1" => Binaries.elf(needed: %w[libc.so.6], payload: "no file loads it"),
      "vendor/love/src/engine.cpp" => "// sources a build compiles from\n",
      "notes/profile.txt" => "the developer's notes\n",
    }.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.binwrite(File.join(folder, path), content)
    end
    File.symlink("libxml2.so.2.9.14", File.join(folder, "tmp/installdir/lib/libxml2.so.2"))
    File.symlink("libxml2.so.2", File.join(folder, "tmp/installdir/lib/libxml2.so"))
    File.symlink("libxml2.so.2.9.14", File.join(folder, "tmp/libxml2/.libs/libxml2.so.2"))
    write_gemspec(folder, files: %w[lib/elsewhere.rb lib/loads.so])
    root = path_gem_project("elsewhere")

    out, err, status = build(File.join(root, "exe/my_app"))

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    shipped = File.join(@dir, "dist/MyApp-x86_64-linux/app/vendor/cache/elsewhere")
    found = Dir.glob("**/*", File::FNM_DOTMATCH, base: shipped).reject { |path| File.basename(path) == "." || File.directory?(File.join(shipped, path)) }
    assert_equal %w[
      elsewhere.gemspec
      lib/elsewhere.rb
      lib/loads.so
      notes/profile.txt
      tmp/installdir/lib/libxml2.so
      tmp/installdir/lib/libxml2.so.2
      tmp/installdir/lib/libxml2.so.2.9.14
      tmp/lib/libother.so.1
      vendor/love/src/engine.cpp
    ], found.sort
    assert_equal "libxml2.so.2.9.14", File.readlink(File.join(shipped, "tmp/installdir/lib/libxml2.so.2"))
    assert_equal Binaries.elf(needed: %w[libc.so.6], payload: "the library"), File.binread(File.join(shipped, "tmp/installdir/lib/libxml2.so.2.9.14"))
  end

  # A gemspec that is a gem's own, listing +files+.
  def write_gemspec(folder, files:)
    File.write(File.join(folder, "elsewhere.gemspec"),
      "Gem::Specification.new { |s| s.name = 'elsewhere'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = #{files.inspect} }\n")
  end

  # A project whose Gemfile takes +name+ (1.0) from the folder of that name
  # beside it.
  def path_gem_project(name)
    root = FakeProject.write(@dir, dependencies: {}, locked: [], remote: @server.url("/"), gemfile: "gem \"#{name}\", path: \"../#{name}\"\n",
      lock_dependencies: ["#{name}!"])
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "PATH\n  remote: ../#{name}\n  specs:\n    #{name} (1.0)\n\n" \
      "#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  #{name} (1.0)\n")}")
    root
  end

  # The gems an app depends on, and their licenses, are its developer's
  # choice and responsibility, not Fledge's. So every one of these ships: a GPL
  # gem, an AGPL native gem shaped like Tokra, a gem that declares no license, a
  # precompiled LGPL gem whose source the lockfile does not pin, an MPL
  # gem, one that names a license SPDX does not know, and a native gem
  # with GNU libiconv's code compiled into it, as nokogiri's precompiled
  # macOS and Windows builds have, that no one has reviewed.
  def test_a_gem_ships_whatever_its_license_and_whatever_its_compiled_files_hold
    gems = [
      FakeGem.build(@gems, "copyleft", "1.0.0", licenses: ["GPL-3.0-only"]),
      FakeGem.build(@gems, "tokraish", "1.0.0", platform: "x86_64-linux-gnu", licenses: ["AGPL-3.0-or-later"],
        files: { "lib/tokraish/tokraish.so" => Binaries.elf(needed: ["libc.so.6"]), "LICENSE" => "AGPL-3.0-or-later\n" }),
      FakeGem.build(@gems, "unlabeled", "1.0.0", licenses: [], files: { "lib/unlabeled.rb" => "" }),
      FakeGem.build(@gems, "binder", "2.0.0", platform: "x86_64-linux", licenses: ["LGPL-2.1-or-later"]),
      FakeGem.build(@gems, "mozilla", "1.0.0", licenses: ["MPL-2.0"]),
      FakeGem.build(@gems, "unknown", "1.0.0", licenses: ["GPL-3.0", "My Own License"]),
      FakeGem.build(@gems, "iconvy", "1.0.0", platform: "x86_64-linux-gnu",
        files: { "lib/iconvy.so" => Binaries.elf(needed: ["libc.so.6"], payload: "UCS-4-INTERNAL MULELAO-1"), "LICENSE" => "MIT\n" }),
    ]
    root = project(dependencies: gems.to_h { |gem| [gem.name, ">= 0"] }, locked: gems)

    _, err, status = build(root)

    assert_equal 0, status, err
    assert_empty err.lines.grep_v(/\ADownloading /), "no warnings, and no verdicts"
    installed = File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5")
    gems.each { |gem| assert_path_exists File.join(installed, "specifications", "#{File.basename(gem.file_name, '.gem')}.gemspec"), gem.name }
    assert_path_exists File.join(installed, "gems/tokraish-1.0.0-x86_64-linux-gnu/lib/tokraish/tokraish.so")
    assert_path_exists File.join(installed, "gems/iconvy-1.0.0-x86_64-linux-gnu/lib/iconvy.so")
    refute_path_exists File.join(@dir, "dist/MyApp-x86_64-linux/notices/GEMS.txt")
  end

  # A gem that arrives compiled needs the glibc its authors compiled it
  # with, as one Fledge compiled does, so the build warns for it too, and
  # says that it was not Fledge's compile and what to do instead.
  def test_a_precompiled_gem_that_needs_a_newer_glibc_than_the_runtimes_is_a_warning
    ferro = FakeGem.build(@gems, "ferro-url", "0.1.1", platform: "x86_64-linux-gnu",
      files: { "lib/ferro/url/ferro_url.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.34]) })
    old = FakeGem.build(@gems, "old-url", "1.0.0", platform: "x86_64-linux-gnu",
      files: { "lib/old/old.so" => Binaries.elf(needed: ["libc.so.6"]) })
    root = project(dependencies: { "ferro-url" => ">= 0", "old-url" => ">= 0" }, locked: [ferro, old])

    _, err, status = build(root)

    assert_equal 0, status, err
    assert_equal [
"fledge build: warning: ferro-url 0.1.1 (x86_64-linux-gnu)'s lib/ferro/url/ferro_url.so needs glibc 2.34, so the app for x86_64-linux " \
  "runs only on Linux with glibc 2.34 or newer, where Fledge's runtime runs on glibc 2.28 and later. The gem arrived compiled, " \
  "and a compiled file needs the glibc it was compiled with or a newer one: use a build of the gem for an older glibc if it has " \
  "one, or have Bundler compile it from its source, with force_ruby_platform: true on its line in the Gemfile, on a Linux with " \
  "an older glibc, such as AlmaLinux 8.\n",
], err.lines.grep(/warning/)
  end

  # A precompiled gem's compiled files ship as its builder linked them,
  # with the builder's Ruby in their RUNPATH (google-protobuf's lists
  # /usr/local/rake-compiler/ruby/...), where Linux's loader would search
  # it first on every computer the app goes to. A folder relative to the
  # file stays, and a file with nothing to take out ships byte for byte.
  def test_a_precompiled_gems_files_ship_without_the_run_paths_of_the_computer_that_built_them
    built = Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib:${ORIGIN}/../lib")
    untouched = Binaries.elf(needed: %w[libc.so.6], runpath: "$ORIGIN/../lib")
    precompiled = FakeGem.build(@gems, "builder", "1.0.0", platform: "x86_64-linux-gnu",
      files: { "lib/builder/a.so" => built, "lib/builder/b.so" => untouched, "lib/builder/c.so" => Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib") })
    root = project(dependencies: { "builder" => ">= 0" }, locked: [precompiled])

    out, err, status = build(File.join(root, "exe/my_app"))

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    shipped = Dir.glob("lib/builder/*.so", base: File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5/gems/builder-1.0.0-x86_64-linux-gnu")).sort
    assert_equal %w[lib/builder/a.so lib/builder/b.so lib/builder/c.so], shipped
    gem_dir = File.join(@dir, "dist/MyApp-x86_64-linux/lib/ruby/gems/4.1.0+5/gems/builder-1.0.0-x86_64-linux-gnu")
    files = shipped.to_h { |path| [path, File.binread(File.join(gem_dir, path))] }
    runpaths = Fledge::Binary.parse(files).transform_values(&:rpaths)
    assert_equal({ "lib/builder/a.so" => ["${ORIGIN}/../lib"], "lib/builder/b.so" => ["$ORIGIN/../lib"], "lib/builder/c.so" => ["$ORIGIN"] }, runpaths)
    assert_equal untouched, files.fetch("lib/builder/b.so")
  end

  # fledge.kdl does not say what a gem's license is or what its compiled
  # files hold, since Fledge does not ask; like any node it does not
  # know, each fails the build, so a stale file is noticed.
  def test_fledge_kdl_nodes_that_judged_gems_are_unknown
    root = project(dependencies: {}, locked: [])
    { "licenses {\n    unlabeled MIT\n}\n" => "licenses", "compiled {\n    mystery\n}\n" => "compiled" }.each do |kdl, node|
      File.write(File.join(root, "fledge.kdl"), kdl)

      _, err, status = build(root)

      assert_equal 1, status
      assert_equal "fledge build: #{File.join(root, 'fledge.kdl')}: #{node} is not a node Fledge knows. " \
        "It knows #{Fledge::Config::Node.sentence(Fledge::Config::NODES)}.\n", err
    end
  end

  def test_a_gem_whose_file_differs_from_the_lockfile_is_refused
    foo = FakeGem.build(@gems, "foo", "1.0.0")
    root = project(dependencies: { "foo" => ">= 0" }, locked: [foo])
    @routes["/gems/foo-1.0.0.gem"] = [200, {}, "not the gem"]

    _, err, status = build(root)

    assert_equal 1, status
    assert_match(/\Afledge build: .*foo-1\.0\.0\.gem.*SHA-256/, err.lines.grep(/SHA-256/).first.to_s)
  end
end
