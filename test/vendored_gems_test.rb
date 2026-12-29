# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require_relative "support/git_repos"
require_relative "support/vendored"

# What a file of vendor/fledge does for, and why a build passes over any
# other (Fledge::VendoredGems).
class VendoredGemsTest < Minitest::Test
  MAC = Fledge::Platform.find("arm64-darwin")
  IOS = Fledge::MobilePlatform.find("ios")
  LIBSYSTEM = "/usr/lib/libSystem.B.dylib"
  PATH = "vendor/fledge/arm64-darwin/greet-1.0.0.tar.gz"

  def setup
    @dir = Dir.mktmpdir
    @root = File.join(@dir, "app")
    FileUtils.mkdir_p(@root)
    FakeRuntime.write(@dir, MAC)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def gem(name = "greet", files: {}, **)
    FakeGem.build(@dir, name, "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "", "lib/#{name}.rb" => "" }.merge(files), **)
  end

  def bundle = Binaries.macho(needed: [LIBSYSTEM])
  def file = File.join(@root, PATH)
  def folder(platform = MAC) = Fledge::VendoredGems::Folder.new(@root, platform)

  def keep(*gems, **) = Vendored.keep_for_mac(@root, @dir, gems, content: bundle, **)

  # The names of the gems among +gems+ that the project's files do for, and
  # the reason for the first one they don't.
  def found(*gems, args: [], platform: MAC, **)
    store = Vendored.store(@root, platform, @dir, **)
    packages = gems.reduce({}) { |all, built| all.merge(Vendored.package(built)) }
    records = store.records(packages, build_args: packages.keys.to_h { |gem| [gem.name, args] })
    [records.keys.map(&:name), packages.keys.filter_map { |gem| store.reason(gem) }.first]
  end

  def test_a_file_does_for_the_gem_it_was_compiled_from
    keep(gem)

    assert_equal [["greet"], nil], found(gem)
  end

  # A desktop's app has a compiled gem as the build that compiled it left
  # it, so what comes back is what went in.
  def test_a_kept_gem_is_the_compiled_gem
    keep(gem)
    packages = Vendored.package(gem)
    kept = Fledge::VendoredGems::Desktop.new(Vendored.store(@root, MAC, @dir), MAC).compiled(packages, build_args: {}).values.first

    assert_equal [["lib/greet/greet.bundle", 0o755, bundle]], kept.built.map { |entry| [entry.path, entry.mode, entry.content] }
    assert_equal %w[gem.build_complete greet greet/greet.bundle], kept.extensions.map(&:path)
    assert_equal ["extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0", [], []], [kept.extension_dir, kept.problems(ruby_version: "4.1.0"), kept.warnings]
  end

  def test_a_gem_with_no_file_says_where_it_would_be
    assert_equal [[], "#{PATH} isn't there"], found(gem)
  end

  def test_a_file_for_another_ruby_or_another_build_of_it_is_passed_over
    keep(gem)

    assert_equal [[], "#{PATH} was compiled for Ruby 4.1.0, and the app you are building has Ruby 4.1.1"], found(gem, ruby: "4.1.1")
    File.binwrite(File.join(@dir, FakeRuntime::OUTFIT), "another archive")
    assert_equal [[], "#{PATH} was compiled for another build of Ruby 4.1.0 than the app you are building has"], found(gem)
  end

  def test_a_file_from_other_files_of_the_gem_is_passed_over
    keep(gem)

    assert_equal [[], "#{PATH} was compiled from other files than greet 1.0.0 has now"], found(gem(files: { "ext/greet.c" => "int x;" }))
  end

  # A gem compiles for the oldest macOS its app runs on, so a file compiled
  # for another one is compiled again. A file for an app that needs no newer
  # macOS than the runtime says nothing of macOS, as before apps could.
  def test_a_file_compiled_for_another_macos_is_passed_over
    keep(gem)

    needing = MAC.needing_macos("27.0")

    assert_equal [[], "#{PATH} was compiled for macOS 26.0, and the app you are building needs macOS 27.0"], found(gem, platform: needing)
    refute Fledge::VendoredGems::Record.read(file).origin.to_h.key?(:macos)
  end

  def test_a_file_compiled_for_the_macos_the_app_needs_says_so
    needing = MAC.needing_macos("27.0")
    store = Vendored.store(@root, needing, @dir)
    packages = Vendored.package(gem)
    store.records(packages, build_args: { "greet" => [] })
    store.keep(packages.keys.fetch(0), into: folder(needing), entries: {}, hidden: Fledge::HiddenFolders.new([@root]))

    assert_equal "27.0", JSON.parse(manifest).dig("origin", "macos")
  end

  # A gem's extconf.rb reads RUBY_PLATFORM to choose what to compile, and a
  # file compiled for iOS while it read the Mac's records none.
  def test_a_file_for_a_phone_that_was_compiled_with_the_macs_ruby_platform_is_passed_over
    FakeRuntime.write(@dir, IOS)
    packages = Vendored.package(gem)
    path = "vendor/fledge/ios/greet-1.0.0.tar.gz"
    keep_for_phone(packages)
    assert_equal "arm64-darwin", Fledge::VendoredGems::Record.read(File.join(@root, path)).origin.ruby_platform

    tampered(File.join(@root, path)) { |said| said["origin"].delete("ruby_platform") }

    assert_equal [[], "#{path} was compiled when RUBY_PLATFORM was not arm64-darwin, which its build may read"], found(gem, platform: IOS)
  end

  def test_a_file_for_a_mac_records_no_ruby_platform
    keep(gem)

    refute Fledge::VendoredGems::Record.read(file).origin.to_h.key?(:ruby_platform)
  end

  private def manifest
    bytes = Zlib.gunzip(File.binread(file))
    Gem::Package::TarReader.new(StringIO.new(bytes)).find { |entry| entry.full_name == Fledge::VendoredGems::Record::MANIFEST }.read
  end

  # An option can hold the developer's folders, which no file may tell of.
  def test_a_file_with_other_build_options_is_passed_over_and_none_holds_them
    keep(gem, args: ["--with-sdl-dir=/Users/you/sdl"])

    assert_equal [["greet"], nil], found(gem, args: ["--with-sdl-dir=/Users/you/sdl"])
    assert_equal [[], "#{PATH} was compiled with other build options than Bundler's settings have for greet (build.greet)"], found(gem)
    refute_includes Zlib.gunzip(File.binread(file)), "/Users/you"
  end

  # An extconf.rb may read the headers of a gem its gem depends on.
  def test_a_file_compiled_beside_another_version_of_a_gem_it_needs_is_passed_over
    headers = -> (text) { FakeGem.build(@dir, "rice", "4.5.0", files: { "include/rice.hpp" => text }) }
    needing = gem(dependencies: { "rice" => ">= 0" })
    keep(needing, headers["one"])

    assert_equal [["greet"], nil], found(needing, headers["one"])
    assert_equal [[], "#{PATH} was compiled with another rice, which its build may use"], found(needing, headers["two"])
  end

  def test_a_file_that_says_it_is_for_another_gem_or_platform_is_passed_over
    keep(gem, gem("other"))
    FileUtils.cp(File.join(@root, "vendor/fledge/arm64-darwin/other-1.0.0.tar.gz"), file)
    assert_equal [[], "#{PATH} is for other 1.0.0 on arm64-darwin, and not for greet 1.0.0 on arm64-darwin"], found(gem)

    keep(gem)
    ios = File.join(@root, "vendor/fledge/ios")
    FileUtils.mkdir_p(ios)
    FileUtils.cp(file, ios)
    assert_equal [[], "vendor/fledge/ios/greet-1.0.0.tar.gz is for greet 1.0.0 on arm64-darwin, and not for greet 1.0.0 on ios"], found(gem, platform: IOS)
  end

  def test_a_damaged_file_is_passed_over
    keep(gem)
    whole = File.binread(file)
    middle = whole.bytesize / 2
    damaged = {
      "cut short" => whole.byteslice(0, middle),
      "empty" => "",
      "no manifest" => rewritten { |members| members.delete(Fledge::VendoredGems::Record::MANIFEST) },
      "no JSON" => rewritten { |members| members[Fledge::VendoredGems::Record::MANIFEST] = "{" },
      "JSON of another shape" => rewritten { |members| members[Fledge::VendoredGems::Record::MANIFEST] = "[]" },
      "other bytes under a file's name" => rewritten { |members| members[members.keys.last] = "other" },
      "a path out of the app" => rewritten { |members| members[Fledge::VendoredGems::Record::MANIFEST].sub!("lib/greet/greet.bundle", "../../greet.bundle") },
      "no type" => rewritten { |members| members[Fledge::VendoredGems::Record::MANIFEST].sub!('"type": "file"', '"type": "fifo"') },
    }

    damaged.each do |how, bytes|
      File.binwrite(file, bytes)

      assert_equal [[], "#{PATH} is damaged"], found(gem), how
    end
  end

  # Somebody could make a file of a megabyte that unpacks to a gigabyte. The
  # process that reads one here has the memory for what a gem holds.
  def test_a_file_that_unpacks_to_far_more_than_a_gem_holds_is_passed_over_before_it_is_unpacked
    keep(gem)
    limit = Fledge::VendoredGems::Record::UNPACKED
    Zlib::GzipWriter.open(file) { |gzip| ((limit / 0x100000) + 64).times { gzip.write("\0" * 0x100000) } }
    inflate = Zlib::Inflate.new(Zlib::MAX_WBITS + 16)

    assert_operator File.size(file) * Fledge::VendoredGems::Record::RATIO, :<, limit
    error = assert_raises(Fledge::VendoredGems::Record::Unusable) { Fledge::VendoredGems::Record.unpacked(File.binread(file), inflate:) }
    assert_equal "unpacks to far more than a compiled gem holds", error.message
    assert_operator inflate.total_out, :<, limit + 0x100000
    assert_equal [[], "#{PATH} unpacks to far more than a compiled gem holds"], found(gem)
  end

  # gzip ends with a checksum of what it packed. Which byte of the file is
  # which depends on the system's zlib, so each is changed in turn: a file is
  # refused, or holds what it held, as when a byte of gzip's header, such as
  # its time, is another.
  def test_a_file_with_any_byte_changed_or_missing_is_damaged_or_the_same
    keep(gem)
    whole = File.binread(file)
    held = Fledge::VendoredGems::Record.read(file)
    taken = whole.bytesize.times.select do |index|
      File.binwrite(file, whole.dup.tap { |bytes| bytes.setbyte(index, bytes.getbyte(index) ^ 1) })
      assert_equal held, Fledge::VendoredGems::Record.read(file), "byte #{index}"
    rescue Fledge::VendoredGems::Record::Unusable => e
      assert_equal "is damaged", e.message
      false
    end

    assert_empty taken.select { |index| index >= whole.bytesize - 8 }, "the checksum and the size, which end the file"
    whole.bytesize.times do |size|
      File.binwrite(file, whole.byteslice(0, size))
      assert_equal "is damaged", assert_raises(Fledge::VendoredGems::Record::Unusable, "cut to #{size}") { Fledge::VendoredGems::Record.read(file) }.message
    end
    File.binwrite(file, "#{whole}more")
    assert_equal [[], "#{PATH} is damaged"], found(gem)
  end

  def test_a_file_in_a_form_this_fledge_does_not_know_is_passed_over
    keep(gem)
    File.binwrite(file, rewritten { |members| members[Fledge::VendoredGems::Record::MANIFEST].sub!('"format": 1', '"format": 2') })

    assert_equal [[], "#{PATH} was written by another version of Fledge, in a form that Fledge #{Fledge::VERSION} doesn't read"], found(gem)
  end

  # The bytes of the file at +path+ with its members, by name, as the block
  # changes them.
  def rewritten(path = file)
    members = {}
    Gem::Package::TarReader.new(StringIO.new(Zlib.gunzip(File.binread(path)))).each { |entry| members[entry.full_name] = entry.read.to_s }
    yield members
    path = File.join(@dir, "rewritten")
    Fledge::RepeatableTarGz.new(path, kind: "a test").write(members.map { |name, bytes| Fledge::VendoredGems::Record::Member.new(name, 0o644, bytes) })
    File.binread(path)
  end

  def test_the_same_result_makes_the_same_bytes
    keep(gem)
    first = File.binread(file)
    keep(gem)

    assert_equal first, File.binread(file)
  end

  # The build installs the extension in lib and in the gem's extensions
  # folder.
  def test_the_same_bytes_at_two_paths_are_held_once
    keep(gem)

    names = Gem::Package::TarReader.new(StringIO.new(Zlib.gunzip(File.binread(file)))).map(&:full_name)
    assert_equal 3, names.size, "the manifest, the extension, and the empty gem.build_complete"
  end

  # An app takes such run paths out too, and they would tell of the Mac.
  def test_a_file_holds_no_run_path_of_the_mac_that_compiled_it
    Vendored.keep_for_mac(@root, @dir, [gem], content: Binaries.macho(needed: [LIBSYSTEM], rpaths: %w[@loader_path/a /opt/b]))

    held = Fledge::VendoredGems::Record.read(file).files("built").first
    assert_equal ["@loader_path/a"], Fledge::Binary.parse({ "x" => held.content }).fetch("x").rpaths
  end

  def test_a_result_that_loads_a_library_from_a_folder_of_this_mac_is_not_kept
    error = assert_raises(Fledge::Error) { Vendored.keep_for_mac(@root, @dir, [gem], content: "loads #{@root}/libx.dylib") }

    assert_includes error.message, "greet 1.0.0's lib/greet/greet.bundle loads a file from a folder of this Mac"
    refute_path_exists file
  end

  def test_the_files_that_no_gem_uses_are_named_and_no_other_platforms
    keep(gem, gem("old"))
    ios = File.join(@root, "vendor/fledge/ios")
    FileUtils.mkdir_p(ios)
    File.write(File.join(ios, "old-1.0.0.tar.gz"), "")
    store = Vendored.store(@root, MAC, @dir)
    store.records(Vendored.package(gem), build_args: {})

    assert_equal ["vendor/fledge/arm64-darwin/old-1.0.0.tar.gz"], folder.unused(store.asked)
    assert_equal [File.join(@root, PATH)], store.kept.map { |gem| folder.path(gem) }
  end

  def test_a_build_says_which_gems_it_took_and_which_files_it_passed_over
    keep(gem, gem("two"))
    File.binwrite(file, "")
    store = Vendored.store(@root, MAC, @dir)
    store.records([gem, gem("two"), gem("three")].reduce({}) { |all, each| all.merge(Vendored.package(each)) }, build_args: {})

    assert_equal [
      "Using two 1.0.0 from vendor/fledge/arm64-darwin, compiled earlier",
      "#{PATH} is damaged, so this build compiles greet 1.0.0. Run fledge vendor to compile it once for every build",
], store.notes
  end

  def test_what_git_ignores_of_the_files_is_named
    store = keep(gem)
    assert_nil folder.ignored(store.kept)

    FakeRepo.git(@root, "init", "--quiet")
    File.write(File.join(@root, ".gitignore"), "vendor/\n")
    assert_equal "vendor", folder.ignored(store.kept)
  end

  # A path gem's origin has to be the same on a Mac and in a checkout on
  # Linux or Windows, and another when a file of it changed.
  def origin(files, ignored: [])
    folder = Dir.mktmpdir("greet", @dir)
    files.merge("greet.gemspec" => "Gem::Specification.new { |s| s.name = 'greet'; s.version = '1.0.0'; s.summary = 'x'; s.authors = ['x'] }\n").each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.binwrite(File.join(folder, path), text)
    end
    gem = Fledge::PathGem.new(name: "greet", version: "1.0.0", folder:, app_path: "greet", glob: "*.gemspec", inside: true)
    Fledge::PathPackage.new(gem, left_out: -> (path) { path if ignored.include?(path) }).origin
  end

  def test_a_path_gems_files_are_the_same_on_every_system
    one = origin({ "ext/greet.c" => "int\nx;\n", "ext/data" => "\0\r\n" })

    assert_equal one, origin({ "ext/greet.c" => "int\r\nx;\r\n", "ext/data" => "\0\r\n" })
    assert_equal one, origin({ "ext/greet.c" => "int\nx;\n", "ext/data" => "\0\r\n", "lib/greet.bundle" => "mine" }, ignored: ["lib/greet.bundle"])
    assert_equal one, origin({ "ext/greet.c" => "int\nx;\n", "ext/data" => "\0\r\n", "vendor/fledge/ios/greet-1.0.0.tar.gz" => "kept" })
    refute_equal one, origin({ "ext/greet.c" => "int\ny;\n", "ext/data" => "\0\r\n" })
    refute_equal one, origin({ "ext/greet.c" => "int\nx;\n", "ext/data" => "\0\n" })
  end

  def test_a_link_is_the_file_that_a_windows_checkout_has_in_its_place
    folder = Dir.mktmpdir("linked", @dir)
    begin
      File.symlink("../a", File.join(folder, "link"))
    rescue NotImplementedError, SystemCallError
      skip "this account may not make a symbolic link"
    end
    plain = Dir.mktmpdir("plain", @dir)
    File.write(File.join(plain, "link"), "../a")
    none = -> (_) { false }

    assert_equal Fledge::GemFolder.new(plain).digest(none), Fledge::GemFolder.new(folder).digest(none)
  end

  def test_a_git_gem_is_the_commit_it_is_locked_at
    root, revision = FakeRepo.write(@dir, "repo", gems: { "greet" => { "lib/greet.rb" => "" } })
    gem = Fledge::GitGem.new(name: "greet", version: "1.0", uri: root, revision:, glob: "gems/greet/*.gemspec", ref: nil, submodules: false)

    assert_equal "git #{revision} as repo-#{revision[0, 12]}", Fledge::GitPackage.new(gem, root).origin
    assert_equal "git #{revision} with submodules as repo-#{revision[0, 12]}", Fledge::GitPackage.new(gem.with(submodules: true), root).origin
  end

  # iOS: each slice's libraries come back with the paths an app has them at.
  def phone = Fledge::VendoredGems::Phone.new(Vendored.store(@root, IOS, @dir))

  def keep_for_phone(packages, foreign: {})
    kept = phone
    kept.records(packages, build_args: {})
    packages.each_key { |gem| kept.keep(gem, Vendored.phone_builds(gem.name, File.join(@dir, "built"), foreign: foreign.fetch(gem.name, {})), into: folder(IOS), hidden: Fledge::HiddenFolders.new([])) }
  end

  def described(build)
    kinds = %i[libraries ffi_libraries foreign_libraries].map { |kind| build.public_send(kind).map { |library| [library.gem, library.file, library.links, File.binread(library.path)] } }
    [*kinds, build.left]
  end

  def test_a_gem_for_a_phone_comes_back_as_its_build_made_it
    packages = Vendored.package(gem)
    foreign = { "greet" => { "libSDL3.a" => "sdl" } }
    keep_for_phone(packages, foreign:)

    kept = phone.builds(packages, build_args: {}, into: File.join(@dir, "into")).values.first

    made = Vendored.phone_builds("greet", File.join(@dir, "again"), foreign: foreign.fetch("greet"))
    assert_equal made.transform_values { |build| described(build) }, kept.transform_values { |build| described(build) }
  end

  # The manifest of the file at +path+, as the block changes it, written
  # back to the file.
  def tampered(path)
    File.binwrite(path, rewritten(path) do |members|
      manifest = JSON.parse(members.fetch(Fledge::VendoredGems::Record::MANIFEST))
      yield manifest
      members[Fledge::VendoredGems::Record::MANIFEST] = JSON.generate(manifest)
    end)
  end

  LINK = { "path" => "0/greet.bundle", "type" => "symlink", "mode" => 0o777 }.freeze

  # What somebody could put in a file to have a build write elsewhere, or
  # that fledge never writes: each is refused as a whole, with nothing of it
  # written.
  FORGED = {
    "a link and then a file at its path" => -> (said, out) { said["entries"]["ios-arm64/libraries"].unshift(LINK.merge("link" => "#{out}/owned")) },
    "a link in a library's place" => -> (said, out) { said["entries"]["ios-arm64/libraries"] = [LINK.merge("link" => "#{out}/owned")] },
    "a file under a link" => -> (said, out) { said["entries"]["ios-arm64/left"].unshift(LINK.merge("path" => "lib", "link" => out)) },
    "a file under a file" => -> (said, _) { said["entries"]["ios-arm64/left"] << said["entries"]["ios-arm64/left"].first.then { |held| held.merge("path" => "#{held['path']}/more") } },
    "one path twice" => -> (said, _) { said["entries"]["ios-arm64/left"] *= 2 },
    "a folder" => -> (said, _) { said["entries"]["ios-arm64/left"] << { "path" => "empty", "type" => "directory", "mode" => 0o755 } },
    "a mode no build leaves" => -> (said, _) { said["entries"]["ios-arm64/libraries"].first["mode"] = 0o4755 },
    "a slice that is a path" => lambda do |said, _|
      said["libraries"]["../../../owned"] = said["libraries"].delete("ios-arm64")
      said["entries"].transform_keys! { |list| list.sub("ios-arm64/", "../../../owned/") }
    end,
    "a slice more" => -> (said, _) { said["libraries"]["ios-x86_64"] = said["libraries"]["ios-arm64"] },
    "a list no build has" => -> (said, _) { said["entries"]["ios-arm64/more"] = [] },
    "a kind of library no build has" => -> (said, _) { said["libraries"]["ios-arm64"]["more"] = [] },
    "a library that no file is of" => -> (said, _) { said["entries"]["ios-arm64/libraries"] = [] },
    "a library's path out of the app" => -> (said, _) { said["libraries"]["ios-arm64"]["libraries"].first["links"] = ["../../owned"] },
    "a line break in a library's path" => -> (said, _) { said["libraries"]["ios-arm64"]["libraries"].first["links"] = ["a\n..\tb"] },
    "a library without a name" => -> (said, _) { said["libraries"]["ios-arm64"]["libraries"].first["name"] = nil },
  }.freeze

  def test_a_file_for_a_phone_that_fledge_never_writes_is_refused_and_nothing_of_it_is_written
    packages = Vendored.package(gem)
    ios = "vendor/fledge/ios/greet-1.0.0.tar.gz"
    FORGED.each do |what, forge|
      keep_for_phone(packages)
      outside = Dir.mktmpdir("outside", @dir)
      into = File.join(Dir.mktmpdir("build", @dir), "a", "b")
      tampered(File.join(@root, ios)) { |said| forge.call(said, outside) }
      kept = phone

      assert_empty kept.builds(packages, build_args: {}, into:), what
      assert_equal "#{ios} is damaged", kept.reason(packages.keys.first), what
      assert_empty Dir.glob("**/owned", base: @dir), what
      assert_empty Dir.children(outside), what
      refute_path_exists into, what
    end
  end

  def test_a_file_for_a_mac_that_fledge_never_writes_is_refused
    {
      "a list of a phone's" => -> (said) { said["entries"]["ios-arm64/left"] = [] },
      "libraries of a phone's" => -> (said) { said["libraries"] = { "ios-arm64" => {} } },
      "two extension folders" => -> (said) { said["entries"]["extension folder"] *= 2 },
      "a file for the extension folder" => -> (said) { said["entries"]["extension folder"] = [said["entries"]["built"].first] },
      "a folder among the gem's files" => -> (said) { said["entries"]["built"] << { "path" => "empty", "type" => "directory", "mode" => 0o755 } },
      "a link where a folder is" => -> (said) { said["entries"]["extensions"].insert(1, { "path" => "greet", "type" => "symlink", "mode" => 0o777, "link" => "/" }) },
      "one path twice" => -> (said) { said["entries"]["built"] *= 2 },
    }.each do |what, forge|
      keep(gem)
      tampered(file, &forge)

      assert_equal [[], "#{PATH} is damaged"], found(gem), what
    end
  end

  # An app has one copy of a library that several gems link, so two copies
  # can't both be the one.
  def test_two_gems_with_different_copies_of_one_library_are_both_passed_over
    packages = Vendored.package(gem).merge(Vendored.package(gem("two")))
    keep_for_phone(packages, foreign: { "greet" => { "libSDL3.a" => "old" }, "two" => { "libSDL3.a" => "new" } })
    kept = phone

    assert_empty kept.records(packages, build_args: {})
    assert_equal [
      "vendor/fledge/ios/greet-1.0.0.tar.gz was compiled with another libSDL3.a than two 1.0.0 was",
      "vendor/fledge/ios/two-1.0.0.tar.gz was compiled with another libSDL3.a than greet 1.0.0 was",
], packages.keys.map { |gem| kept.reason(gem) }
  end

  # A Fledge::MobileExtensions that gives each gem's extensions, whose
  # libSDL3.a is +sdl+'s bytes.
  Compiling = Struct.new(:packages, :folder, :sdl) do
    def builds(_tree) = packages.keys.to_h { |gem| [gem, Vendored.phone_builds(gem.name, folder, foreign: sdl ? { "libSDL3.a" => sdl } : {})] }
  end

  def phone_extensions(packages, sdl: nil)
    @asked = []
    Fledge::VendoredGems::PhoneExtensions.new(packages, kept: phone, build_args: {}, work: File.join(@dir, "work")) do |lacking|
      @asked << lacking.keys.map(&:name)
      Compiling.new(lacking, File.join(@dir, "now"), sdl)
    end
  end

  def test_an_app_whose_gems_are_all_kept_compiles_nothing
    packages = Vendored.package(gem)
    keep_for_phone(packages)
    extensions = phone_extensions(packages)

    refute_predicate extensions, :lacking?
    built = extensions.call("no runtime")
    assert_empty @asked
    assert_equal %w[ios-arm64 ios-arm64-simulator], built.targets.keys
    assert_equal ["greet/greet"], built.targets.values.first.libraries.map(&:feature)
  end

  def test_only_the_gems_with_no_file_are_compiled
    packages = Vendored.package(gem).merge(Vendored.package(gem("two")))
    keep_for_phone(Vendored.package(gem))
    extensions = phone_extensions(packages)

    assert_predicate extensions, :lacking?
    assert_equal ["greet/greet", "two/two"], extensions.call("tree").targets.values.first.libraries.map(&:feature)
    assert_equal [[["two"]], ["two"]], [@asked, extensions.fresh.keys.map(&:name)]
  end

  # When the library a gem links from outside it changed since another was
  # compiled with it, both have to have the one the app gets.
  def test_a_gem_kept_with_another_copy_of_a_library_is_compiled_again_beside_the_one_that_links_it_now
    packages = Vendored.package(gem).merge(Vendored.package(gem("two")))
    keep_for_phone(Vendored.package(gem), foreign: { "greet" => { "libSDL3.a" => "old" } })

    built = phone_extensions(packages, sdl: "new").call("tree")
    assert_equal [["two"], %w[greet two]], @asked.map(&:sort)
    assert_equal ["new"], built.targets.values.first.foreign_libraries.map { |library| File.binread(library.path) }

    phone_extensions(packages, sdl: "old").call("tree")
    assert_equal [["two"]], @asked
  end
end
