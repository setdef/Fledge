# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gem_app_build"
require_relative "support/git_repos"
require_relative "support/mobile_build"
require_relative "support/vendored"

# fledge vendor and fledge ios vendor, and the builds that use what they
# wrote, through real streams, on fake runtimes, which compile nothing: the
# files are the tests' own (Vendored). test/integration/vendor_test.rb
# compiles on a Mac.
class VendorCommandTest < Minitest::Test
  include GemAppBuild

  FOLDER = "vendor/fledge/arm64-darwin"
  PLATFORMS = ["ruby", *Fledge::Platform.names].freeze
  IOS = Fledge::MobilePlatform.find("ios")
  MACHO = Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"])

  def setup
    super
    FakeRuntime.write_mobile(@runtimes, IOS)
  end

  def source(name)
    FakeGem.build(@gems, name, "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise 'compiled'\n", "lib/#{name}.rb" => "# #{name}\n" })
  end

  # A console app that locks the source of each of +gems+.
  def app(*gems)
    root = project(dependencies: gems.to_h { |gem| [gem.name, ">= 0"] }, locked: gems, platforms: PLATFORMS)
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\nidentifier \"com.example.MyApp\"\n")
    root
  end

  def run_command(command, *argv, host: "arm64-darwin-25", phone: nil, **)
    out = StringIO.new
    err = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
    made = command.new(out:, err:, env:, host: Gem::Platform.new(host), sums: FakeRuntime.sums(@runtimes), gemspec_loads: NO_GEMSPEC_LOADS, phone:)
    status = Dir.chdir(@dir) { made.perform(*argv) }
    [out.string, err.string, status]
  end

  def vendor(root, prune: false, **)
    run_command(Fledge::CLI::Vendor, Fledge::CLI::Vendor::Options.new(path: root, prune:), **)
  end

  def keep(root, *gems, **) = Vendored.keep_for_mac(root, @runtimes, gems, content: MACHO, **)

  # Every file of the folder +path+, by path, with its bytes.
  def files(path)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: path).reject { |file| File.directory?(File.join(path, file)) }.to_h { |file| [file, File.binread(File.join(path, file))] }
  end

  def test_only_a_mac_compiles_for_apples_systems
    root = app(source("greet"))

    { nil => ["fledge vendor", "macOS"], IOS => ["fledge ios vendor", "iOS"] }.each do |phone, (command, system)|
      out, err, status = vendor(root, host: "x86_64-linux", phone:)

      assert_equal [1, ""], [status, out]
      assert_equal "#{command}: Apple's tools, which compile a gem for #{system}, run only on a Mac, and this computer is x86_64-linux. " \
        "Run #{command} on a Mac, such as a CI service's, and bring its vendor/fledge folder here.\n", err
    end
  end

  def test_an_app_with_nothing_to_compile_says_so_and_writes_nothing
    pure = FakeGem.build(@gems, "pure", "1.0.0")
    [project(dependencies: { "pure" => ">= 0" }, locked: [pure], platforms: PLATFORMS), FakeApp.write(@dir)].product([nil, IOS]).each do |root, phone|
      out, err, status = vendor(root, phone:)

      assert_equal [0, ""], [status, out], err
      lockfile = File.join(root, "Gemfile.lock")
      why = File.file?(lockfile) ? "each is Ruby alone, or #{Regexp.escape(lockfile)} locks a build of it" : "it has no Gemfile"
      assert_match(/^fledge (ios )?vendor: \w+ has no gem to compile for (ios|arm64-darwin): #{why}\.$/, err)
      refute_path_exists File.join(root, "vendor")
    end
  end

  # The fake runtime's Ruby compiles nothing, so a gem that this compiled
  # again would fail.
  def test_a_gem_with_a_file_that_does_for_it_is_not_compiled_again
    greet = source("greet")
    root = app(greet)
    keep(root, greet)
    before = files(File.join(root, "vendor"))

    out, err, status = vendor(root)

    assert_equal [0, "#{File.join(root, FOLDER, 'greet-1.0.0.tar.gz')}\n"], [status, out], err
    refute_includes err, "has no gem to compile"
    assert_equal before, files(File.join(root, "vendor"))
  end

  def test_the_files_nothing_uses_are_named_and_go_only_when_asked
    greet = source("greet")
    root = app(greet)
    keep(root, greet, source("old"))
    old = "#{FOLDER}/old-1.0.0.tar.gz"

    _, err, status = vendor(root)
    assert_equal 0, status, err
    assert_includes err, "fledge vendor: Nothing uses #{old} any longer. To delete such files, run fledge vendor --prune.\n"
    assert_path_exists File.join(root, old)

    _, err, status = vendor(root, prune: true)
    assert_equal 0, status, err
    assert_includes err, "fledge vendor: Deleted #{old}, which nothing used.\n"
    assert_equal ["greet-1.0.0.tar.gz"], Dir.children(File.join(root, FOLDER))
  end

  # A project can hold a link where the files go, to a folder of the
  # developer's that has files of such names.
  def test_a_link_on_the_way_to_the_files_is_refused_and_nothing_is_written_or_deleted_there
    greet = source("greet")
    %w[vendor vendor/fledge vendor/fledge/arm64-darwin].each do |link|
      root = app(greet)
      FileUtils.rm_rf(File.join(root, "vendor"))
      outside = Dir.mktmpdir("outside", @dir)
      FileUtils.mkdir_p(File.join(root, File.dirname(link)))
      File.symlink(outside, File.join(root, link))
      theirs = File.join(outside, "#{FOLDER.delete_prefix(link)}/theirs-1.0.0.tar.gz")
      FileUtils.mkdir_p(File.dirname(theirs))
      File.write(theirs, "theirs")

      [false, true].each do |prune|
        out, err, status = vendor(root, prune:)

        assert_equal [1, ""], [status, out], link
        assert_equal "fledge vendor: #{link} is a symbolic link, and fledge writes and deletes compiled gems only in the project's own folders. " \
          "Put a folder in its place, then run it again.\n", err.lines.last, link
      end
      assert_equal ["theirs"], files(outside).values, link
      assert_raises(Fledge::Error, link) { keep(root, greet) }
      assert_equal ["theirs"], files(outside).values, link
    end
  end

  def test_a_project_whose_git_ignores_the_folder_is_told
    greet = source("greet")
    root = app(greet)
    FakeRepo.git(root, "init", "--quiet")
    File.write(File.join(root, ".gitignore"), "/vendor/\n")
    keep(root, greet)

    _, err, status = vendor(root)

    assert_equal 0, status, err
    assert_includes err, "fledge vendor: warning: git ignores vendor, so a commit leaves these files out."
  end

  def test_an_app_that_ships_this_computers_libraries_is_refused
    root = app(source("greet"))
    File.write(File.join(root, "fledge.kdl"), "accept-additional-license-obligations {\n    libraries \"libSDL3.0.dylib\"\n}\n")

    _, err, status = vendor(root)

    assert_equal 1, status
    assert_includes err, "so the app is built only on a Mac, which compiles its gems in each build."
  end

  # Linux and Windows build the app a Mac builds, from the same files.
  def test_a_mac_app_is_built_from_the_files_on_every_system
    greet = source("greet")
    root = app(greet)
    keep(root, greet)

    archives = %w[arm64-darwin-25 x86_64-linux x64-mingw-ucrt].map do |computer|
      out, err, status = build("--target", "arm64-darwin", root, host: computer)

      assert_equal [0, "#{absolute('dist/MyApp-arm64-darwin.tar.gz')}\n"], [status, out], "#{computer}: #{err}"
      assert_includes err.lines, "Using greet 1.0.0 from #{FOLDER}, compiled earlier\n", computer
      files(File.join(@dir, "dist/MyApp-arm64-darwin")).reject { |path, _| path.end_with?("MyApp") }
    end

    gems = "lib/ruby/gems/4.1.0+5"
    app = archives.first
    ["gems/greet-1.0.0/lib/greet/greet.bundle", "extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0/greet/greet.bundle"].each { |path| assert_equal MACHO, app.fetch("#{gems}/#{path}") }
    assert app.key?("#{gems}/extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0/gem.build_complete")
    assert_empty app.keys.grep(/vendor/), "vendor/fledge never ships"
    archives.drop(1).each { |other| assert_equal app, other }
  end

  def test_every_gem_with_no_file_that_does_for_it_is_named_with_what_to_run
    one, two, three = %w[one two three].map { |name| source(name) }
    root = app(one, two, three)
    keep(root, one, two)
    File.binwrite(File.join(root, FOLDER, "two-1.0.0.tar.gz"), "")

    out, err, status = build("--target", "arm64-darwin", root)

    assert_equal [1, ""], [status, out]
    assert_equal [
      "two 1.0.0 has an extension, which only a Mac compiles, since Apple's SDK may run only on a Mac, and #{FOLDER}/two-1.0.0.tar.gz is damaged.",
      "three 1.0.0 has an extension, which only a Mac compiles, since Apple's SDK may run only on a Mac, and #{FOLDER}/three-1.0.0.tar.gz isn't there.",
].sort,
      err.lines.grep(/has an extension/).map { |line| line.delete_prefix("fledge build:   ").chomp }.sort
    assert_includes err, "fledge build: Run fledge vendor on a Mac, and bring its vendor/fledge folder here"
  end

  # What a file brings is judged as what a build compiled is.
  def test_a_library_a_kept_gem_needs_is_judged
    greet = source("greet")
    root = app(greet)
    Vendored.keep_for_mac(root, @runtimes, [greet], content: Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]))

    _, err, status = build("--target", "arm64-darwin", root)

    assert_equal 1, status
    assert_includes err, "libffi.dylib"
  end

  NEEDS_27 = "macos {\n    minimum-version \"27.0\"\n}\n"

  # The files of an app that needs a newer macOS than the runtime may need
  # that one, and fledge vendor and the build take them as compiled for it.
  def test_an_app_that_needs_a_newer_macos_takes_gems_compiled_for_it
    greet = source("greet")
    root = app(greet)
    File.write(File.join(root, "fledge.kdl"), NEEDS_27, mode: "a")
    Vendored.keep_for_mac(root, @runtimes, [greet], content: Binaries.macho(minos: "27.0"), macos: "27.0")

    _, err, status = vendor(root)
    assert_equal 0, status, err

    %w[arm64-darwin-25 x86_64-linux x64-mingw-ucrt].each do |computer|
      _, err, status = build("--target", "arm64-darwin", root, host: computer)

      assert_equal 0, status, "#{computer}: #{err}"
      assert_includes File.readlines(File.join(@dir, "dist/MyApp-arm64-darwin/fledge.cfg"), chomp: true), "macos_minimum = 27.0", computer
    end
  end

  def test_a_gem_that_needs_a_newer_macos_than_the_app_is_refused_with_the_line_to_write
    greet = source("greet")
    root = app(greet)
    Vendored.keep_for_mac(root, @runtimes, [greet], content: Binaries.macho(minos: "27.0"))

    _, err, status = build("--target", "arm64-darwin", root)

    assert_equal 1, status
    assert_includes err, "greet 1.0.0's lib/greet/greet.bundle needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 and later. " \
      "To have the app need macOS 27.0, write macos { minimum-version \"27.0\" } in fledge.kdl."
  end

  def phone_build(root, host) = run_command(Fledge::CLI::Build, Fledge::CLI::Build::Options.new(out: "dist", path: root), host:, phone: IOS)

  def keep_for_phone(root, *gems)
    kept = Fledge::VendoredGems::Phone.new(Vendored.store(root, IOS, @runtimes))
    packages = gems.reduce({}) { |all, gem| all.merge(Vendored.package(gem)) }
    kept.records(packages, build_args: {})
    packages.each_key { |gem| kept.keep(gem, Vendored.phone_builds(gem.name, File.join(@dir, "built")), into: Fledge::VendoredGems::Folder.new(root, IOS), hidden: Fledge::HiddenFolders.new([])) }
  end

  def test_an_ios_project_is_written_from_the_files_on_every_system
    greet = source("greet")
    root = app(greet)
    keep_for_phone(root, greet)

    projects = %w[arm64-darwin-25 x86_64-linux x64-mingw-ucrt].map do |computer|
      out, err, status = phone_build(root, computer)

      assert_equal [0, "#{absolute('dist/MyApp-ios')}\n"], [status, out], "#{computer}: #{err}"
      assert_includes err.lines, "Using greet 1.0.0 from vendor/fledge/ios, compiled earlier\n", computer
      files(File.join(@dir, "dist/MyApp-ios"))
    end

    project = projects.first
    assert_equal "greet for ios-arm64", project.fetch("Libraries/ios-arm64/fledgeext.greet.greet.bundle")
    assert_includes project.fetch("Libraries/ios-arm64-simulator/fledge.links"), "fledgeext.greet.greet.bundle\tlib/ruby/gems/4.1.0+5/gems/greet-1.0.0/lib/greet/greet.bundle\n"
    assert_empty project.keys.grep(/vendor/)
    projects.drop(1).each { |other| assert_equal project, other }
  end

  def test_an_ios_project_names_every_gem_with_no_file
    one, two = %w[one two].map { |name| source(name) }
    root = app(one, two)
    keep_for_phone(root, one)

    _, err, status = phone_build(root, "x86_64-linux")

    assert_equal 1, status
    assert_includes err, "two 1.0.0 has an extension to compile for ios, which takes Xcode's compilers, and vendor/fledge/ios/two-1.0.0.tar.gz isn't there. " \
      "Run fledge ios vendor on a Mac"
    refute_includes err, "one 1.0.0 has"
  end

  def test_ios_gems_with_files_are_not_compiled_again
    greet = source("greet")
    root = app(greet)
    keep_for_phone(root, greet)

    out, err, status = vendor(root, phone: IOS)

    assert_equal [0, "#{File.join(root, 'vendor/fledge/ios/greet-1.0.0.tar.gz')}\n"], [status, out], err
  end
end
