# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/license_evidence"
require_relative "support/outfit_tree"
require_relative "../tasks/runtime_builder"

# The parts of rake runtime that need no compiler: the pins it reads and
# the license audit it runs before it archives. CI's legs build real
# runtimes, and test/integration/built_app_test.rb runs them.
class RuntimeBuilderTest < Minitest::Test
  LEAKED = { "RUBYOPT" => "-rbundler/setup", "BUNDLE_GEMFILE" => "/nowhere/Gemfile", "RUBYLIB" => "/nowhere/lib" }.freeze

  def builder(name)
    RuntimeBuilder.new(platform: Fledge::Platform.find(name))
  end

  # bundle exec rake runtime sets RUBYOPT=-rbundler/setup, which the
  # miniruby of a cross build on the build machine cannot load without
  # rbconfig; the steps run as they do under ruby tasks/runtime_builder.rb.
  def test_a_step_runs_without_the_bundler_variables_of_the_rake_that_started_it
    seen = with_env(LEAKED) do
      Dir.mktmpdir do |dir|
        out = File.join(dir, "seen")
        builder("x86_64-linux").run("env", out:)
        File.read(out)
      end
    end

    assert_match(/^PATH=/i, seen)
    assert_empty(seen.lines.grep(/\A(#{LEAKED.keys.join('|')})=/))
  end

  def test_a_captured_step_runs_without_the_bundler_variables_of_the_rake_that_started_it
    seen = with_env(LEAKED) { builder("x86_64-linux").capture("env") }

    assert_match(/^PATH=/i, seen)
    assert_empty(seen.lines.grep(/\A(#{LEAKED.keys.join('|')})=/))
  end

  def with_env(variables)
    saved = ENV.to_h.slice(*variables.keys)
    ENV.update(variables)
    yield
  ensure
    variables.each_key { |name| saved.key?(name) ? ENV[name] = saved[name] : ENV.delete(name) }
  end

  # Every desktop platform takes Outfit's ruby from the release the outfit
  # pin lists (the phones' are test/mobile_runtime_test.rb's).
  def test_every_desktop_platform_takes_outfits_ruby
    Fledge::Platform.names.each do |name|
      assert_match(%r{\Ahttps://github\.com/outfit-rb/builds/releases/download/v[\d.]+/ruby-.+\.tar\.gz\z}, builder(name).outfit_pin.fetch("url"), name)
    end
  end

  # llvm-mingw is pinned for each platform that builds the Windows
  # runtime, on Windows itself, and for each that reads a runtime's
  # compiled files with its tools.
  def test_llvm_mingw_is_pinned_for_every_platform_that_builds_the_windows_runtime
    pin = builder("x64-mingw-ucrt").sources.fetch("llvm-mingw")

    assert_equal %w[aarch64-linux aarch64-mingw-ucrt arm64-darwin x64-mingw-ucrt x86_64-linux], pin.fetch("hosts").keys.sort
    pin.fetch("hosts").each_value do |host|
      assert_match(%r{\Ahttps://github\.com/mstorsjo/llvm-mingw/releases/download/#{pin.fetch('version')}/llvm-mingw-#{pin.fetch('version')}-ucrt-}, host.fetch("url"))
      assert_match(/\A\h{64}\z/, host.fetch("sha256"))
    end
  end

  # A pin names mirrors only where RuntimeBuilder#fetch_pin reads it, so
  # that a mirror is tried: .github/scripts/fetch_pin.rb, which alone reads
  # the replaceability pins.
  def test_only_the_pins_fetch_pin_reads_name_mirrors_and_each_is_https
    mirrored = mirrored_pins(builder("x86_64-linux").sources)

    assert_equal [%w[replaceability musl]], mirrored.keys.sort
    mirrored.each_value do |urls|
      refute_empty urls
      urls.each { |url| assert_match(%r{\Ahttps://}, url) }
    end
  end

  def mirrored_pins(node, path = [])
    return {} unless node.is_a?(Hash)

    own = node.key?("mirrors") ? { path => node.fetch("mirrors") } : {}
    node.except("mirrors").reduce(own) { |found, (key, child)| found.merge(mirrored_pins(child, path + [key])) }
  end

  # A release publishes these beside each runtime, and fledge build
  # downloads the first by the name Fledge::Runtimes gives it.
  def test_the_assets_are_named_for_the_version_and_platform
    assert_equal({
      runtime: "fledge-runtime-1.2.3-x86_64-linux.tar.gz",
      sbom: "fledge-runtime-1.2.3-x86_64-linux.spdx.json",
      notices: "fledge-runtime-1.2.3-x86_64-linux-NOTICES.txt",
      sources: "fledge-runtime-1.2.3-x86_64-linux-lgpl-sources.tar.gz",
    }, builder("x86_64-linux").assets(version: "1.2.3"), "the names are the same whether or not a release publishes the bundle")
    assert_equal Fledge::Runtimes.file_name(Fledge::Platform.find("x64-mingw-ucrt")), builder("x64-mingw-ucrt").assets.fetch(:runtime)
  end

  # ADR 111: a Linux or Windows platform's opt-in runtime is built
  # whole, in a folder of its own, and published beside the default
  # runtime under names of its own, which Fledge::Runtimes downloads.
  def test_a_opt_in_runtime_is_built_apart_and_named_for_its_platform_and_marked_opt_in
    linux = Fledge::Platform.find("x86_64-linux")
    copyleft = RuntimeBuilder.new(platform: linux, opt_in: true)
    default = builder("x86_64-linux")

    assert_equal({
      runtime: "fledge-runtime-1.2.3-x86_64-linux-optin.tar.gz",
      sbom: "fledge-runtime-1.2.3-x86_64-linux-optin.spdx.json",
      notices: "fledge-runtime-1.2.3-x86_64-linux-optin-NOTICES.txt",
      sources: "fledge-runtime-1.2.3-x86_64-linux-optin-lgpl-sources.tar.gz",
    }, copyleft.assets(version: "1.2.3"))
    assert_equal Fledge::Runtimes.file_name(linux, opt_in: true), File.basename(copyleft.archive_path)
    assert_equal ["fledge-runtime-x86_64-linux-optin", "fledge-runtime-x86_64-linux"], [copyleft.top, default.top]
    assert_equal "#{default.build_dir}-optin", copyleft.build_dir
    refute_equal default.key_path, copyleft.key_path
    windows = RuntimeBuilder.new(platform: Fledge::Platform.find("aarch64-mingw-ucrt"), opt_in: true)
    assert_equal "fledge-runtime-1.2.3-aarch64-mingw-ucrt-optin.tar.gz", windows.assets(version: "1.2.3").fetch(:runtime)
  end

  # Only the platforms of Linux and Windows have an opt-in runtime to
  # choose, and macOS's is built and published before a project can.
  def test_a_platform_with_no_opt_in_runtime_has_none_to_build
    [RuntimeBuilder.platform("ios")].each do |platform|
      error = assert_raises(Fledge::UsageError) { RuntimeBuilder.new(platform:, opt_in: true) }
      assert_equal "#{platform} has no opt-in runtime: only the platforms of linux and windows have one", error.message
    end
  end

  # rake "runtime[PLATFORM,optin]" and ruby tasks/runtime_builder.rb
  # PLATFORM optin build the opt-in runtime, and nothing after the
  # platform its default one.
  def test_the_word_after_the_platform_chooses_the_opt_in_runtime
    assert_equal [true, false], [RuntimeBuilder.opt_in?("optin"), RuntimeBuilder.opt_in?(nil)]
    error = assert_raises(Fledge::UsageError) { RuntimeBuilder.opt_in?("gpl") }
    assert_equal "gpl is not a kind of runtime: write optin for the platform's opt-in runtime, or nothing for its default runtime", error.message
  end

  # A Linux opt-in runtime ships an LGPL library, and Windows NSIS, whose
  # license asks for its source, so their releases carry the source; a
  # default Linux runtime and macOS ship neither. The mobile runtimes carry three each
  # (test/mobile_runtime_test.rb).
  def test_a_release_publishes_every_platforms_assets_and_the_lgpl_sources_where_they_ship
    assets = RuntimeBuilder.release_assets(version: "1.2.3")

    assert_equal 42, assets.size
    assert_equal assets.sort, assets
    Fledge::Platform.names.each { |name| refute_includes assets, "fledge-runtime-1.2.3-#{name}-dev.tar.gz" }
    assert_includes assets, "fledge-runtime-1.2.3-x64-mingw-ucrt-lgpl-sources.tar.gz"
    assert_includes assets, "fledge-runtime-1.2.3-aarch64-mingw-ucrt-lgpl-sources.tar.gz"
    %w[x86_64-linux aarch64-linux arm64-darwin].each { |name| refute_includes assets, "fledge-runtime-1.2.3-#{name}-lgpl-sources.tar.gz" }
    assert_includes assets, "fledge-runtime-1.2.3-arm64-darwin.spdx.json"
    %w[x86_64-linux aarch64-linux x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-optin.tar.gz"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-optin-lgpl-sources.tar.gz"
    end
    assert_includes assets, "fledge-runtime-1.2.3-arm64-darwin-optin.tar.gz"
    refute_includes assets, "fledge-runtime-1.2.3-arm64-darwin-optin-lgpl-sources.tar.gz"
  end

  # ADR 111's opt-in runtime of each Linux and Windows platform is
  # published beside its default runtime.
  def test_a_release_publishes_a_linux_or_windows_platforms_opt_in_runtime_beside_its_default
    %w[x86_64-linux aarch64-linux x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      assert_equal [[name, false], [name, true]], RuntimeBuilder.released(name).map { |each| [each.platform.name, each.opt_in?] }
    end
    assert_equal [["arm64-darwin", false], ["arm64-darwin", true]], RuntimeBuilder.released("arm64-darwin").map { |each| [each.platform.name, each.opt_in?] }
    assert_equal [["ios", false]], RuntimeBuilder.released("ios").map { |each| [each.platform.name, each.opt_in?] }
  end

  def files(root)
    Dir.glob("**/*", base: root).select { |path| File.file?(File.join(root, path)) }.sort
  end

  # A small Linux runtime made of real (small) ELF files, shaped like
  # the one the Linux recipe stages, which a tool here must read: Fledge's
  # launcher and bin/ruby, and a ruby of Outfit's, whose notices and SBOM
  # the stage keeps. Returns the sources.yml that pins them.
  def linux_stage(root, folder)
    TestReaders.need(self, :elf)
    {
      "launcher" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "GCC: ("),
      "bin/ruby" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "GCC: ( ruby: could not run "),
    }.each do |path, bytes|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.binwrite(File.join(root, path), bytes)
    end
    outfit = {
"lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash"),
"lib/ruby/4.0.0/set.rb" => "class Set; end\n",
"notices/sources/libxcrypt/BUILD.txt" => "how it was built\n",
}
    OutfitTree.new(root, outfit).tap(&:write).sources(File.join(folder, "sources.yml"))
  end

  def test_license_writes_the_notices_and_sbom_of_a_runtime_that_meets_the_policy
    Dir.mktmpdir do |stage|
      report = nil
      built = RuntimeBuilder.new(platform: Fledge::Platform.find("x86_64-linux"), sources: linux_stage(stage, Dir.mktmpdir))
      out, = capture_io { report = built.license(stage) }

      assert_equal "x86_64-linux: 2 files in 3 components meet Outfit's rulings\n", out
      assert_empty report.violations
      assert_equal %w[NOTICES.txt sbom.spdx.json outfit].sort, Dir.children(File.join(stage, "notices")).sort
      notices = File.read(File.join(stage, "notices/NOTICES.txt"))
      sbom = JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json")))
      commit = LicenseAudit.commit
      assert_includes notices, "https://github.com/setdef/Fledge/tree/#{commit}"
      assert_includes notices, "The ruby in this runtime is Outfit's"
      assert_equal "fledge-runtime-x86_64-linux", sbom.fetch("name")
      assert_equal ["Tool: fledge-license-audit-#{commit}"], sbom.dig("creationInfo", "creators")
      refute_includes [notices, JSON.generate(sbom)].join, Fledge::VERSION
      assert_equal %w[./bin/ruby ./launcher], sbom.fetch("files").map { |file| file.fetch("fileName") }
    end
  end

  # An opt-in runtime's notices send its recipient to its own source
  # bundle, and its SBOM names it, not the default runtime beside it.
  def test_license_names_the_opt_in_runtime_in_its_notices_and_sbom
    Dir.mktmpdir do |stage|
      sources = linux_stage(stage, Dir.mktmpdir)
      FileUtils.mkdir_p(File.join(stage, "tools"))
      File.binwrite(File.join(stage, "tools/appimage-runtime"), Binaries.elf(payload: LicenseEvidence.appimage_runtime))
      copyleft = RuntimeBuilder.new(platform: Fledge::Platform.find("x86_64-linux"), opt_in: true, sources:)
      capture_io { copyleft.license(stage) }

      notices = File.read(File.join(stage, "notices/NOTICES.txt"))
      assert_includes notices, "fledge-runtime-VERSION-x86_64-linux-optin-lgpl-sources.tar.gz"
      refute_includes notices, "fledge-runtime-VERSION-x86_64-linux-lgpl-sources.tar.gz"
      assert_equal "fledge-runtime-x86_64-linux-optin", JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json"))).fetch("name")
    end
  end

  # The build's gate: a runtime that breaks the policy is never archived.
  def test_license_refuses_a_runtime_with_libxcrypt_linked_into_bin_ruby_or_a_gpl_gem
    Dir.mktmpdir do |stage|
      sources = linux_stage(stage, Dir.mktmpdir)
      File.binwrite(File.join(stage, "bin/ruby"), Binaries.elf(needed: %w[libc.so.6], payload: "GCC: ( yescrypt-ROMhash"))
      gems = File.join(stage, "lib/ruby/gems/4.0.0")
      write_spec(gems, "copyleft", "1.0.0", licenses: ["GPL-3.0-only"])
      FileUtils.mkdir_p(File.join(gems, "gems/copyleft-1.0.0"))
      File.write(File.join(gems, "gems/copyleft-1.0.0/copyleft.rb"), "")

      error = assert_raises(LicenseAudit::Failure) { RuntimeBuilder.new(platform: Fledge::Platform.find("x86_64-linux"), sources:).license(stage) }
      assert_includes error.message, "static-copyleft: bin/ruby: holds libxcrypt's code"
      assert_includes error.message, "gem-copyleft-1.0.0 is GPL-3.0-only, which Outfit has no ruling on"
      refute_path_exists File.join(stage, "notices/NOTICES.txt")
    end
  end

  def write_spec(gems, name, version, default: false, executables: [], licenses: [])
    folder = File.join(gems, "specifications", *("default" if default))
    FileUtils.mkdir_p(folder)
    spec = Gem::Specification.new do |s|
      s.name = name
      s.version = version
      s.summary = name
      s.authors = ["x"]
      s.executables = executables
      s.licenses = licenses
    end
    File.write(File.join(folder, "#{name}-#{version}.gemspec"), spec.to_ruby)
  end

  def test_install_rubygems_defaults_replaces_a_hook_already_there_with_fledges
    Dir.mktmpdir do |ruby|
      defaults = File.join(ruby, "4.1.0+6/rubygems/defaults")
      FileUtils.mkdir_p(defaults)
      File.write(File.join(ruby, "4.1.0+6/rubygems.rb"), "module Gem; end\n")
      FileUtils.mkdir_p(File.join(ruby, "site_ruby/4.1.0+6"))
      File.write(File.join(defaults, "operating_system.rb"), "module Gem; end\n")

      builder("x64-mingw-ucrt").install_rubygems_defaults(ruby)

      assert_equal File.read(File.join(RuntimeBuilder::ROOT, "runtime/rubygems/operating_system.rb")),
        File.read(File.join(defaults, "operating_system.rb"))
    end
  end

  # Ruby's own tree names the folder of its library: MAJOR.MINOR.0 for a
  # release, with its ABI version for a preview or a revision of master.
  def test_ruby_abi_is_the_folder_that_holds_rubygems
    Dir.mktmpdir do |ruby|
      FileUtils.mkdir_p(File.join(ruby, "gems/4.1.0+5"))
      FileUtils.mkdir_p(File.join(ruby, "site_ruby/4.1.0+5"))
      error = assert_raises(RuntimeError) { RuntimeBuilder.ruby_abi(ruby) }
      assert_equal "#{ruby} holds no one Ruby standard library: ", error.message

      FileUtils.mkdir_p(File.join(ruby, "4.1.0+5"))
      File.write(File.join(ruby, "4.1.0+5/rubygems.rb"), "module Gem; end\n")
      assert_equal "4.1.0+5", RuntimeBuilder.ruby_abi(ruby)
    end
  end

  # The archive's file name carries the version of the release that
  # publishes it, and its top folder none, so that a later release
  # publishes the same archive under its own name.
  # A run takes a runtime that a run at another version built, and names
  # its files for its own version, leaving every other platform's alone.
  def test_a_runtime_built_at_another_version_is_named_for_this_one
    Dir.mktmpdir do |folder|
      old = builder("x86_64-linux").assets(version: "0.17.0").values
      other = builder("aarch64-linux").assets(version: "0.17.0").values
      (old + other).each { |name| File.write(File.join(folder, name), name) }

      named = builder("x86_64-linux").name_assets(folder, version: "0.18.1")

      assert_equal builder("x86_64-linux").assets(version: "0.18.1").values.sort, named.sort
      assert_equal (named + other).sort, Dir.children(folder).sort
      assert_equal old.first, File.read(File.join(folder, "fledge-runtime-0.18.1-x86_64-linux.tar.gz"))
      assert_empty builder("x86_64-linux").name_assets(folder, version: "0.18.1")
    end
  end

  # A platform's opt-in runtime travels in its default runtime's
  # artifact, so the run that takes one names both for its version.
  def test_a_opt_in_runtime_built_at_another_version_is_named_for_this_one_with_its_default
    Dir.mktmpdir do |folder|
      released = RuntimeBuilder.released("aarch64-linux")
      released.flat_map { |each| each.assets(version: "0.17.0").values }.each { |name| File.write(File.join(folder, name), name) }

      named = released.flat_map { |each| each.name_assets(folder, version: "0.18.1") }

      assert_equal released.flat_map { |each| each.assets(version: "0.18.1").values }.sort, named.sort
      assert_equal named.sort, Dir.children(folder).sort
      assert_equal "fledge-runtime-0.17.0-aarch64-linux-optin.tar.gz", File.read(File.join(folder, "fledge-runtime-0.18.1-aarch64-linux-optin.tar.gz"))
    end
  end

  def test_the_runtimes_folder_is_named_for_its_platform_alone
    assert_equal "fledge-runtime-aarch64-linux", builder("aarch64-linux").top
    assert_equal "fledge-runtime-#{Fledge::VERSION}-aarch64-linux.tar.gz", File.basename(builder("aarch64-linux").archive_path)
  end

  def test_a_unix_runtime_builds_only_on_its_own_platform
    darwin = Fledge::Platform.find("arm64-darwin")
    linux = Fledge::Platform.find("x86_64-linux")

    error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: darwin, host: linux).call }
    assert_equal "arm64-darwin runtimes build on arm64-darwin only; this is x86_64-linux", error.message
  end

  # Stands in for the builder where a recipe compiles, keeping the
  # commands it would run; readelf answers with no libraries needed.
  class Commands
    attr_reader :ran

    def initialize
      @ran = []
    end

    def run(*command, **)
      @ran << command
    end

    def capture(*)
      ""
    end
  end

  # A glibc runtime's every ELF file is held to the runtime's glibc
  # floor, the programs the builder compiles as much as the Ruby's own
  # extensions, so a build machine's newer glibc cannot raise it unseen.
  def test_a_glibc_runtime_names_each_file_that_needs_a_newer_glibc_than_its_floor
    TestReaders.need(self, :elf)
    Dir.mktmpdir do |stage|
      {
        "launcher" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]),
        "bin/ruby" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17]),
        "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6]),
        "lib/ruby/4.1.0+5/x86_64-linux/socket.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41]),
        "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n",
        "tools/appimage-runtime" => Binaries.elf,
      }.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(stage, path)))
        File.binwrite(File.join(stage, path), bytes)
      end

      needing = RuntimeBuilder::GlibcRuntime.needing_glibc(stage, readers: TestReaders.all)

      assert_equal({ "bin/ruby" => "2.34", "launcher" => "2.34", "lib/ruby/4.1.0+5/x86_64-linux/socket.so" => "2.41" }, needing)
      assert_equal ["bin/ruby (2.34)", "launcher (2.34)", "lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"],
        RuntimeBuilder::GlibcRuntime.above_floor(needing, "2.17")
      assert_equal ["lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"], RuntimeBuilder::GlibcRuntime.above_floor(needing, "2.34")
    end
  end

  # The macOS launcher alone compiles documents.c, which takes the
  # documents Launch Services opened the app with, and links Carbon and
  # CoreServices for it; bin/ruby, which Launch Services never starts,
  # links neither. clang's analyzer checks documents.c with the rest.
  def test_only_the_macos_launcher_takes_the_documents_the_app_was_opened_with
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "prefix")
      FileUtils.mkdir_p(File.join(prefix, "include", "ruby-4.1.0", "arm64-darwin23"))
      commands = Commands.new
      recipe = RuntimeBuilder::OutfitDarwin.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, prefix)
      documents = File.join(RuntimeBuilder::Recipe::LAUNCHER, "documents.c")
      stage = File.join(dir, "stage")

      recipe.__send__(:link_programs, stage, "libruby.4.1.dylib")
      launcher, ruby = commands.ran.slice_after { |command| command.first == "codesign" }.to_a

      assert_includes launcher.select { |command| command.include?("--analyze") }.map { |command| command[-3] }, documents
      assert_equal %w[CoreFoundation CoreServices Carbon], frameworks_linked(launcher)
      assert_equal %w[CoreFoundation], frameworks_linked(ruby)
      refute_includes ruby.flatten, documents
    end
  end

  # The frameworks the link command among +commands+, the one with
  # -Wl,-pie, names.
  def frameworks_linked(commands)
    commands.find { |command| command.include?("-Wl,-pie") }.each_cons(2).select { |flag, _| flag == "-framework" }.map(&:last)
  end

  # A Windows runtime builds on any computer that llvm-mingw has a release
  # for, since nothing of its build runs on Windows alone.
  def test_a_windows_runtime_builds_wherever_llvm_mingw_runs
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each { |name| assert_equal Fledge::Platform.names.sort, builder(name).hosts.sort, name }
  end

  # A ruby of Outfit's comes with its description, which stays as Outfit's
  # SBOM lists it: Outfit's Windows rubies write it with CRLF.
  def test_a_description_the_ruby_came_with_is_kept
    Dir.mktmpdir do |stage|
      file = File.join(stage, Fledge::RuntimeContents::DESCRIPTION)
      File.binwrite(file, "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\r\n")

      RuntimeBuilder::RubyDescription.write(stage)

      assert_equal "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\r\n", File.binread(file)
    end
  end

  # A Ruby names a preview or a development build only in the
  # RUBY_DESCRIPTION it compiles into its program or library (version.h
  # and version.c), so the build reads it there, in every runtime's
  # layout, as far as the platform's name, which differs between an iOS
  # runtime's slices and an Android runtime's ABIs, and writes it into
  # the runtime for fledge build (Fledge::RuntimeContents).
  def test_the_runtimes_ruby_description_is_read_from_its_ruby_and_written_beside_it
    preview = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)"
    library = -> (description) { "\x7FELF\0#{description}\0ruby: %s\0".b }
    stages = {
      preview => { "bin/ruby" => library.call("#{preview} [x86_64-linux]"), "lib/ruby/4.1.0+5/set.rb" => "" },
      "#{preview} (shared)" => { "lib/libruby.4.1.dylib" => library.call("#{preview} [arm64-darwin]") },
    }
    stages.each do |expected, files|
      Dir.mktmpdir do |stage|
        files.each { |path, bytes| FileUtils.mkdir_p(File.dirname(File.join(stage, path))) && File.binwrite(File.join(stage, path), bytes) }

        RuntimeBuilder::RubyDescription.write(stage)

        assert_equal "#{expected.delete_suffix(' (shared)')}\n", File.read(File.join(stage, Fledge::RuntimeContents::DESCRIPTION))
      end
    end
  end

  # A runtime whose Ruby names no version, or two, is not built.
  def test_a_runtime_whose_ruby_names_no_one_description_is_refused
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "bin"))
      File.binwrite(File.join(stage, "bin", "ruby"), "\x7FELF\0".b)
      error = assert_raises(RuntimeError) { RuntimeBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds no Ruby whose RUBY_DESCRIPTION names it", error.message

      FileUtils.mkdir_p(File.join(stage, "lib"))
      File.binwrite(File.join(stage, "bin", "ruby"), "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) [arm64-darwin]\0")
      File.binwrite(File.join(stage, "lib", "libruby.4.1.dylib"), "ruby 4.1.0 (2026-12-25 revision 0123456789) [arm64-darwin]\0")
      error = assert_raises(RuntimeError) { RuntimeBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds Rubies that describe themselves differently: ruby 4.1.0 (2026-12-25 revision 0123456789); " \
        "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)", error.message
    end
  end
end
