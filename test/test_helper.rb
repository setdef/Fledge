# frozen_string_literal: true

# Under pym (tasks/pym.rb), the PATH that started it. pym is an app
# Fledge built, whose launcher puts the app's Ruby first on PATH, and pym
# hands that PATH to the tests, so a test that starts ruby or bundle by
# name, or restores the environment from before Bundler, would start
# pym's Ruby in place of Fledge's.
if (path = ENV["FLEDGE_TESTS_PATH"])
  ENV["PATH"] = path
  ENV["BUNDLER_ORIG_PATH"] = path if ENV.key?("BUNDLER_ORIG_PATH")
end

lib = File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require "fledge"

require "minitest/autorun"
require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "support/windows_program"

# The runtimes the integration tests build apps from, in tmp/runtime or
# the folder FLEDGE_RUNTIME_DIR names, are this checkout's own, which
# no release lists: every fledge build they run is told so, and says
# on standard error that its runtime is unchecked. A unit test passes
# its environment in and is untouched by this.
ENV["FLEDGE_RUNTIME_DIR_UNCHECKED"] = "1"

# Builds runtime archives shaped like the ones rake runtime writes, small
# enough for a unit test: a launcher that is a shell script (on Windows,
# the real Windows runtime's launchers when they are at hand
# in an integration test, FakeRuntime.windows), a library file, Ruby's rbconfig.rb and a default
# gem's specification where a real runtime keeps them, and, except on
# Windows, whose runtimes hold none, a symlink, under one top folder.
module FakeRuntime
  LAUNCHER = "#!/bin/sh\necho launched\n"
  # Windows launchers where no real Windows runtime is at hand
  # (FakeRuntime.windows): only Windows' own tools read a program, and
  # only on Windows.
  WINDOWS_CONSOLE = WindowsProgram.bytes
  WINDOWS_GUI = WindowsProgram.bytes(subsystem: WindowsProgram::GUI)

  # Each runtime's Ruby's architecture, as its rbconfig.rb records it:
  # rv-ruby's macOS build is for macOS 14 (Darwin 23).
  ARCH = {
"arm64-darwin" => "arm64-darwin23",
"x86_64-linux" => "x86_64-linux",
"aarch64-linux" => "aarch64-linux",
"x64-mingw-ucrt" => "x64-mingw-ucrt",
"aarch64-mingw-ucrt" => "aarch64-mingw-ucrt",
"x86_64-linux-musl" => "x86_64-linux-musl",
"aarch64-linux-musl" => "aarch64-linux-musl",
"ios" => "arm64-darwin",
"android" => "aarch64-linux-android",
}.freeze

  # Ruby's rbconfig.rb for +platform+'s runtime, with what Fledge reads.
  def self.rbconfig(platform)
    "module RbConfig\n  CONFIG = {}\n  CONFIG[\"MAJOR\"] = \"4\"\n  CONFIG[\"MINOR\"] = \"1\"\n  CONFIG[\"TEENY\"] = \"0\"\n" \
      "  CONFIG[\"arch\"] = \"#{ARCH.fetch(platform.name)}\"\nend\n"
  end

  # The archive of Outfit's every fake kit is joined with, which holds a
  # folder and nothing in it, so that the runtime is what the kit holds;
  # and where its kit says Outfit publishes it.
  OUTFIT = "ruby-fake.tar.gz"
  OUTFIT_URL = "https://example.invalid/releases/download/v0.0.0/#{OUTFIT}".freeze

  # Writes a SHA256SUMS of every kit in +directory+, as a release's lists
  # its kits, and returns the file's path: a build of the test's own
  # runtimes then checks them as fledge build checks a release's, with no
  # network.
  def self.sums(directory)
    path = File.join(directory, "SHA256SUMS")
    archives = Dir.glob("fledge-kit-*", base: directory).sort
    File.write(path, archives.map { |name| "#{Digest::SHA256.file(File.join(directory, name)).hexdigest}  #{name}\n" }.join)
    path
  end

  # The file name of +platform+'s runtime as fledge build looks it up.
  def self.archive_name(platform, opt_in: false)
    Fledge::Runtimes.file_name(platform, opt_in:)
  end

  # Writes the runtime for +platform+ into +directory+, and beside it the
  # kit and the archive of Outfit's that Fledge::Runtimes joins into it,
  # each named as it expects, and returns the runtime's path. +extra+
  # entries (paths relative to the runtime's top folder) go in after the
  # rest.
  def self.write(directory, platform, extra: [], launcher: LAUNCHER, opt_in: false, outfit_url: OUTFIT_URL)
    write_runtime(directory, platform, opt_in:, outfit_url:, entries: [
      *launchers(platform, launcher),
      *ruby(platform.windows? ? "ruby/lib/ruby" : "lib/ruby", platform),
      *((platform.windows? || Gem.win_platform?) ? [] : [Fledge::Entry.symlink("lib/current", "ruby")]),
      *(extra.map(&:path).include?(Fledge::Sbom::PATH) ? [] : [sbom("Fledge" => "MIT")]),
      *extra,
    ])
  end

  # Writes the runtime of +entries+ for +platform+ and its two parts into
  # +directory+, and returns the runtime's path.
  def self.write_runtime(directory, platform, entries:, opt_in:, outfit_url: OUTFIT_URL)
    name = archive_name(platform, opt_in:)
    top = File.basename(name, Fledge::Runtimes::EXTENSION)
    outfit = pack(File.join(directory, OUTFIT), File.basename(OUTFIT, Fledge::Runtimes::EXTENSION), [])
    pair = { "outfit" => { "url" => outfit_url, "sha256" => Digest::SHA256.file(outfit).hexdigest } }
    pack(File.join(directory, Fledge::Runtimes.kit_name(platform, opt_in:)), top,
      [*entries, Fledge::Entry.file(Fledge::RuntimeJoin::MANIFEST, JSON.generate(pair))])
    pack(File.join(directory, name), top, entries)
  end

  # A runtime's software bill of materials, called +name+, of components
  # named by the keys of +licenses+ under their values.
  def self.sbom(licenses, name = nil)
    Fledge::Entry.file(Fledge::Sbom::PATH, JSON.generate({ "name" => name.to_s, "packages" => packages(licenses) }))
  end

  # The bill of materials of a runtime on a ruby Outfit built, which
  # refers to Outfit's bill for that ruby (outfit_sbom), of components
  # named by the keys of +licenses+ under their values.
  def self.sbom_beside_outfits(licenses)
    refers = [{ "externalDocumentId" => "DocumentRef-outfit-ruby" }]
    Fledge::Entry.file(Fledge::Sbom::PATH, JSON.generate("externalDocumentRefs" => refers, "packages" => packages(licenses)))
  end

  # The bill of materials of the ruby Outfit built, which a runtime on
  # that ruby keeps beside its own, of components named by the keys of
  # +licenses+ under their values.
  def self.outfit_sbom(licenses)
    Fledge::Entry.file(Fledge::Sbom::REFERRED, JSON.generate("packages" => packages(licenses)))
  end

  private_class_method def self.packages(licenses)
    licenses.map.with_index { |(name, license), index| { "SPDXID" => "SPDXRef-Package-#{index}", "name" => name, "licenseConcluded" => license } }
  end

  # Writes +entries+ under the folder +top+ into the archive +path+, as
  # rake runtime packs a runtime, but with each entry's mode and link
  # whatever the disk here can keep, and returns +path+. Each archive is packed once in a test run and copied
  # wherever it is asked for again, as the same bytes: most tests write
  # every platform's runtime, and packing each anew took most of their
  # time.
  def self.pack(path, top, entries)
    FileUtils.cp(packed(File.basename(path), top, entries), path)
    path
  end

  # The archive named +name+ of +entries+ under +top+, packed the first
  # time it is asked for, into a folder the test run removes at its end.
  private_class_method def self.packed(name, top, entries)
    @packed ||= {}
    @packed[[name, top, entries]] ||= begin
      @cache ||= Dir.mktmpdir("fake-runtimes").tap { |dir| Minitest.after_run { FileUtils.rm_rf(dir) } }
      Dir.mktmpdir("fake-runtime") do |stage|
        folder = File.join(stage, top)
        FileUtils.mkdir_p(folder)
        entries.each { |entry| entry.write_into(folder) unless entry.type == :symlink && Gem.win_platform? }
        FileUtils.mkdir_p(File.join(@cache, @packed.size.to_s))
        known = entries.to_h { |entry| [entry.path, entry] }
        Fledge::Archive.pack(folder, to: File.join(@cache, @packed.size.to_s, name), known:)
      end
    end
  end

  # The fake Android runtime's outfit.links: json's parser, for each ABI.
  ANDROID_LINKS = { "arm64-v8a" => "aarch64-linux-android", "x86_64" => "x86_64-linux-android" }.map do |abi, arch|
    "#{abi}\tliboutfittedrubyext.4.1.0+5.#{arch}.json.ext.parser.so\tlib/ruby/4.1.0+5/#{arch}/json/ext/parser.so\n"
  end.join.freeze

  # Writes the runtime for the phone +phone+ (a Fledge::MobilePlatform)
  # into +directory+, shaped as a phone's runtime is, and returns its path: for
  # iOS, Fledge's XCFramework and Outfit's, whose two slices each hold a
  # Ruby; for Android, an
  # AARs, Fledge's and Outfit's, beside one Ruby, with outfit.links naming
  # the one extension of Ruby's own Outfit's AAR holds for each ABI
  # (ANDROID_LINKS), unless
  # +links+ is false, as 0.17.0's runtime, which linked them in, has
  # none, and with +more_links+ after them; each with its CA certificates
  # and notices. An iOS runtime
  # whose Ruby is +dynamic+ holds OutfittedRuby.framework in each slice, and
  # lists no extensions, whose frameworks only Xcode's tools could make.
  def self.write_mobile(directory, phone, links: true, dynamic: false, more_links: "", opt_in: false, extra: [])
    rubies = (phone.name == "ios") ? %w[ios-arm64 ios-arm64-simulator].map { |slice| "OutfittedRuby.xcframework/#{slice}/" } : [""]
    libraries = if phone.name == "ios"
      %w[FledgeRuby.xcframework OutfittedRuby.xcframework].map { |xcframework| Fledge::Entry.file("#{xcframework}/Info.plist", "<plist/>\n") }
    else
      %w[FledgeRuby.aar OutfittedRuby.aar].map { |aar| Fledge::Entry.file(aar, "PK aar") }
    end
    write_runtime(directory, phone, opt_in:, entries: [
      *libraries,
      *rubies.flat_map do |prefix|
        [
          *ruby("#{prefix}lib/ruby", phone),
          Fledge::Entry.file("#{prefix}libexec/cert.pem", "certificates\n"),
          Fledge::Entry.file("#{prefix}include/ruby-4.1.0+5/ruby.h", "/* ruby.h */\n"),
          *(dynamic ? [Fledge::Entry.file("#{prefix}OutfittedRuby.framework/Info.plist", "<plist/>\n")] : []),
        ]
      end,
      *((phone.name == "ios") ? [] : [Fledge::Entry.file("include/fledge_ruby.h", "/* fledge_ruby.h */\n")]),
      *((phone.name == "ios") ? [] : [Fledge::Entry.file("bin/rake", "#!/bin/sh\n# rake's wrapper\n", mode: 0o755)]),
      *((phone.name == "ios" || !links) ? [] : [Fledge::Entry.file("outfit.links", ANDROID_LINKS + more_links)]),
      Fledge::Entry.file("notices/NOTICES.txt", "Fledge's runtime for #{phone}\n"),
      *(extra.map(&:path).include?(Fledge::Sbom::PATH) ? [] : [sbom("Fledge" => "MIT")]),
      *extra,
    ])
  end

  # The launchers of +platform+'s runtime: +launcher+, and on Windows the
  # console and windowed programs: the real runtime's (FakeRuntime.windows)
  # where there is one, since only a real program shows what Windows makes
  # of it.
  def self.launchers(platform, launcher)
    return [Fledge::Entry.file("launcher", launcher, mode: 0o755)] unless platform.windows?

    windows || [Fledge::Entry.file("launcher.exe", WINDOWS_CONSOLE, mode: 0o755), Fledge::Entry.file("launcherw.exe", WINDOWS_GUI, mode: 0o755)]
  end

  class << self
    # Whether the running test is an integration test, which may read a
    # runtime a build left behind; a unit
    # test never does, so its verdict does not depend on what the
    # checkout holds. Tier sets it before each test.
    attr_accessor :real
  end

  # The launchers and llvm-readobj of the real Windows runtime, in
  # FLEDGE_RUNTIME_DIR or tmp/runtime, on Windows, where they run, for an
  # integration test (FakeRuntime.real); or nil.
  def self.windows
    return nil unless Gem.win_platform? && real
    return @windows if defined?(@windows)

    archive = windows_archive
    @windows = archive ? unpack_windows(archive) : nil
  end

  # The path of the real Windows runtime that +windows+ unpacks, which is
  # named for this version, or nil where this computer has none.
  def self.windows_archive
    return nil unless Gem.win_platform? && real

    runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../tmp/runtime", __dir__))
    archive = File.join(runtimes, Fledge::Runtimes.file_name(Fledge::Platform.local))
    archive if File.file?(archive)
  end

  private_class_method def self.unpack_windows(archive)
    Dir.mktmpdir("windows-runtime") do |dir|
      Fledge::Archive.unpack(archive, into: dir)
      top = Dir.glob(File.join(dir, "*")).first.to_s
      %w[launcher.exe launcherw.exe tools/llvm-readobj.exe].map do |path|
        Fledge::Entry.file(path, File.binread(File.join(top, path)), mode: 0o755)
      end
    end
  end

  # The icon files of test/fixtures/windowed_app, named as Fledge::Icon names
  # them, written into +root+ under +base+.
  def self.icons(root, base = "icon")
    source = File.expand_path("../test/fixtures/windowed_app/icons", __dir__)
    Dir.children(source).each { |name| FileUtils.cp(File.join(source, name), File.join(root, name.sub("icon", base))) }
  end

  # Ruby's library folder at +lib+: a library file, +platform+'s
  # rbconfig.rb, and a default gem, json 2.18.0, and a bundled gem, csv
  # 3.3.5.
  def self.ruby(lib, platform)
    gems = "#{lib}/gems/4.1.0+5"
    [
      Fledge::Entry.file("#{lib}/stdlib.rb", "# stdlib\n"),
      Fledge::Entry.file("#{lib}/4.1.0+5/fake-arch/rbconfig.rb", rbconfig(platform)),
      Fledge::Entry.file("#{gems}/specifications/default/json-2.18.0.gemspec", "# json\n"),
      Fledge::Entry.file("#{gems}/specifications/csv-3.3.5.gemspec", "# csv\n"),
      Fledge::Entry.file("#{gems}/specifications/rdoc-7.0.4.gemspec", "# rdoc\n"),
      Fledge::Entry.file("#{gems}/plugins/rdoc_plugin.rb", "require_relative '../gems/rdoc-7.0.4/lib/rubygems_plugin.rb'\n"),
    ]
  end
end

# The tools the tests read compiled files with (Fledge::Binary::Readers):
# this computer's own, as fledge build uses them, and for the formats
# they do not read, LLVM's, in the folder FLEDGE_LLVM names (CI's gate
# sets it to the pinned llvm-mingw's bin). A test of a format no tool here
# reads skips, unless FLEDGE_REQUIRE_READERS is set, as the gate sets it.
module TestReaders
  # This computer's operating system, as Fledge::Platform#os names it.
  def self.os
    return "windows" if Gem.win_platform?

    RUBY_PLATFORM.include?("darwin") ? "darwin" : "linux"
  end

  # The readers, all of them: with the real Windows runtime's
  # llvm-readobj only in an integration test (FakeRuntime.real).
  def self.all
    @all ||= {}
    @all[FakeRuntime.real] ||= begin
      local = Fledge::Binary::Readers.local(os, readobj: (readobj if FakeRuntime.real))
      llvm = ENV.fetch("FLEDGE_LLVM", "")
      llvm.empty? ? local : local.merge(Fledge::Binary::Readers.llvm(llvm))
    end
  end

  # The real Windows runtime's llvm-readobj, on Windows, written where
  # it runs, or nil.
  def self.readobj
    return @readobj if defined?(@readobj)

    @readobj = unpack_readobj
  end

  private_class_method def self.unpack_readobj
    entry = FakeRuntime.windows&.find { |file| file.path == "tools/llvm-readobj.exe" } or return nil
    dir = Dir.mktmpdir("readobj")
    Minitest.after_run { FileUtils.rm_rf(dir) }
    entry.write_into(dir)
    File.join(dir, entry.path)
  end

  # Skips +test+ unless a tool here reads each of +formats+.
  def self.need(test, *formats)
    missing = formats.reject { |format| all.reads?(format) }
    return if missing.empty?

    message = "no tool on this computer reads #{missing.join(' or ')} files; set FLEDGE_LLVM to an LLVM bin folder"
    ENV["FLEDGE_REQUIRE_READERS"] ? test.flunk(message) : test.skip(message)
  end
end

# What a unit test of something else gives Fledge::Bundle in place of
# Fledge::Bundle::GemspecLoads, which starts a Ruby: a gemspec that loads
# and requires no file. test/integration/gemspec_loads_test.rb tests the
# real one.
NO_GEMSPEC_LOADS = -> (_path, **) { [] }

# Writes a minimal app, a folder with a main.rb, and returns its path. Its
# .git folder, which never ships, keeps a search for its project's root
# from going above it.
module FakeApp
  def self.write(directory, name = "hello")
    root = File.join(directory, name)
    FileUtils.mkdir_p(File.join(root, ".git"))
    File.write(File.join(root, "main.rb"), "puts 'hi'\n")
    root
  end
end

# Each test's tier is its file's folder (tasks/test_tiers.rb), and only
# an integration test may read a runtime a build left behind
# (FakeRuntime.real), so a unit test gives the same verdict whatever
# tmp/runtime holds.
module Tier
  INTEGRATION = File.join(__dir__, "integration", "")

  def before_setup
    file = self.class.instance_method(name).source_location.first
    FakeRuntime.real = File.expand_path(file).start_with?(INTEGRATION)
    super
  end
end
Minitest::Test.prepend(Tier)

# Each test starts in an empty folder of its own, so a relative path a
# test or the code under it writes lands there, and goes with the folder,
# rather than in the checkout. A mutant of lib/ that forgets where it was
# told to write, as pym's do under rake misses, is then caught by the
# test's assertions and leaves nothing in the working tree (#492).
module ScratchWorkingDirectory
  def before_setup
    @scratch_folder_of_the_test = Dir.mktmpdir("fledge-test")
    @folder_before_the_test = Dir.pwd
    Dir.chdir(@scratch_folder_of_the_test)
    super
  end

  def after_teardown
    super
  ensure
    Dir.chdir(@folder_before_the_test)
    FileUtils.rm_rf(@scratch_folder_of_the_test)
  end
end
Minitest::Test.prepend(ScratchWorkingDirectory)
