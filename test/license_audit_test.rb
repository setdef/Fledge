# frozen_string_literal: true

# SPDX-FileComment: Adapted from test/license_audit_test.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/license_evidence"
require_relative "support/outfit_tree"
require_relative "../tasks/license_audit"
require "stringio"

# The license audit against small runtime trees shaped like a Linux
# runtime, built from real (minimal) ELF files and gem specifications,
# with a ruby of Outfit's in each (OutfitTree), and checked against the
# real runtime/licenses.yml. CI runs it against the real runtimes and the
# whole trees they come from.
class LicenseAuditTest < Minitest::Test
  ZLIB = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__)).dig("appimage-zlib", "version")
  ARCH = "lib/ruby/4.1.0+5/x86_64-linux"

  # The platforms the tests here audit, each with the ruby of Outfit's
  # that the tree holds (OutfitTree).
  PLATFORMS = %w[x86_64-linux aarch64-linux x64-mingw-ucrt android].freeze

  # Outfit's ruby here is its libcrypt, which Fledge's launcher loads. The
  # tree is Fledge's launcher and RubyGems defaults beside it, and a gem
  # that the ruby's SBOM doesn't list, which is Fledge's to account for.
  OUTFIT = { "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash") }.freeze

  def setup
    TestReaders.need(self, :elf)
    @tree = Dir.mktmpdir("license-audit")
    @pins = Dir.mktmpdir("license-audit-pins")
    write("launcher", Binaries.elf(needed: %w[libcrypt.so.2 libm.so.6 libc.so.6 ld-linux-x86-64.so.2], payload: "GCC: (Ubuntu 13.3.0)"))
    write("lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb", "# Fledge's RubyGems defaults for a built app.\n")
    write_gem("csv", "3.3.5", ["Ruby", "BSD-2-Clause"])
    outfit(OUTFIT)
  end

  def teardown
    FileUtils.rm_rf([@tree, @pins].compact)
  end

  # Outfit's opt-in ruby here, which keeps libxcrypt's source as the map
  # lists it.
  def optin_outfit
    outfit(OUTFIT.merge("notices/sources/libxcrypt/BUILD.txt" => "how it was built\n"))
  end

  # Gives Outfit's ruby in the tree the +files+, which are paths in it,
  # and lists the opt-in only +components+ in its SBOM.
  def outfit(files, components: [])
    @outfit = OutfitTree.new(@tree, files, components:)
    @outfit.write
    @sources = @outfit.sources(File.join(@pins, "sources.yml"), platforms: PLATFORMS)
  end

  def write(path, content)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  def write_gem(name, version, licenses, executables: [])
    spec = Gem::Specification.new do |gem|
      gem.name = name
      gem.version = version
      gem.summary = name
      gem.authors = ["someone"]
      gem.licenses = licenses
      gem.executables = executables
    end
    write("lib/ruby/gems/4.1.0+5/specifications/#{name}-#{version}.gemspec", spec.to_ruby)
    write("lib/ruby/gems/4.1.0+5/gems/#{name}-#{version}/lib/#{name}.rb", "module #{name.capitalize}; end\n")
    write("lib/ruby/gems/4.1.0+5/gems/#{name}-#{version}/LICENSE.txt", "#{licenses.join(' or ')}\n")
  end

  # Writes RubyGems' cache/NAME-VERSION.gem holding +files+, as the tar
  # of metadata.gz and data.tar.gz that RubyGems writes.
  def write_cached_gem(name, version, files)
    data = StringIO.new(+"".b)
    Gem::Package::TarWriter.new(data) { |tar| files.each { |path, bytes| tar.add_file(path, 0o644) { |io| io.write(bytes) } } }
    gem = StringIO.new(+"".b)
    Gem::Package::TarWriter.new(gem) { |tar| tar.add_file("data.tar.gz", 0o444) { |io| io.write(Zlib.gzip(data.string)) } }
    write("lib/ruby/gems/4.1.0+5/cache/#{name}-#{version}.gem", gem.string)
  end

  def audit(opt_in: false, map: LicenseAudit::MAP)
    LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0", opt_in:, map:).call
  end

  # Adds a component of x86_64-linux with +fields+ to a copy of the map,
  # which @map_path then names.
  def add_component(id, fields)
    map = YAML.safe_load_file(@map_path || LicenseAudit::MAP)
    map.fetch("components") << {
"id" => id,
"name" => id,
"version" => "1",
"kind" => "program",
"download" => "https://example.invalid/#{id}",
"ships" => "tools/#{id}",
"platforms" => ["x86_64-linux"],
}.merge(fields)
    @map_path = File.join(@pins, "map.yml")
    File.write(@map_path, map.to_yaml)
  end

  def rules(report)
    report.violations.map { |violation| [violation.rule, violation.path] }
  end

  def test_a_runtime_of_fledges_files_and_outfits_ruby_meets_the_policy
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_equal %w[fledge gem-csv-3.3.5 gcc-runtime ruby-main].sort, report.present.map(&:id).sort
    assert_equal "lib/libcrypt.so.2", report.links.fetch("launcher").fetch("libcrypt.so.2")
    assert_equal :system, report.links.fetch("launcher").fetch("libc.so.6")
  end

  def test_each_file_belongs_to_the_most_specific_component_or_is_outfits
    report = audit
    owners = report.owners.transform_values(&:id)

    assert_equal "fledge", owners.fetch("lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb")
    assert_equal "gem-csv-3.3.5", owners.fetch("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/csv.rb")
    assert_equal ["lib/libcrypt.so.2"], report.vouched.keys - ["notices/outfit/NOTICES.txt", "notices/outfit/sbom.spdx.json"]
    refute_includes owners, "lib/libcrypt.so.2"
  end

  # A preview's folders are named for its ABI (4.1.0+5), and a revision
  # of Ruby's master may name another (4.1.0+6): the tree says which.
  def test_the_folders_of_rubys_library_are_named_as_the_tree_names_them
    FileUtils.mv(File.join(@tree, "lib/ruby/4.1.0+5"), File.join(@tree, "lib/ruby/4.1.0+6"))
    FileUtils.mv(File.join(@tree, "lib/ruby/gems/4.1.0+5"), File.join(@tree, "lib/ruby/gems/4.1.0+6"))
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_equal "fledge", report.owners.fetch("lib/ruby/4.1.0+6/rubygems/defaults/operating_system.rb").id
    assert_includes report.present.find { |component| component.id == "gem-csv-3.3.5" }.ships, "lib/ruby/gems/4.1.0+6/gems/csv-3.3.5"
  end

  def test_a_tree_with_two_ruby_libraries_is_refused
    write("lib/ruby/4.0.0/set.rb", "class Set; end\n")

    error = assert_raises(ArgumentError) { audit }
    assert_equal "#{File.expand_path(@tree)} holds more than one Ruby library: 4.0.0/, 4.1.0+5/", error.message
  end

  def test_a_file_no_component_owns_fails
    write("stray.txt", "hello\n")

    assert_includes rules(audit), ["unaccounted", "stray.txt"]
  end

  # Fledge's RubyGems defaults are a text file, so a compiled file at their
  # path is one that their component does not list.
  def test_a_compiled_file_its_component_does_not_list_fails
    write("lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb", Binaries.elf(needed: %w[libc.so.6], payload: "# Fledge's RubyGems defaults"))

    assert_includes rules(audit), ["unlisted-binary", "lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb"]
  end

  def test_libxcrypt_compiled_into_another_file_fails
    write("bin/ruby", Binaries.elf(needed: %w[libc.so.6], payload: "yescrypt-ROMhash"))

    assert_includes rules(audit), ["static-copyleft", "bin/ruby"]
  end

  # AppImage's runtime as Fledge builds it: static, with libfuse (LGPL)
  # and permissive libraries linked in, each proven by its own string.
  APPIMAGE_RUNTIME = LicenseEvidence.appimage_runtime.freeze

  # libfuse may be linked into AppImage's runtime, which is not Fledge's
  # own, because Fledge publishes the runtime's source and libfuse's;
  # the audit finds every library it says is linked in.
  def test_libfuse_linked_into_the_appimage_runtime_whose_source_is_published_passes
    optin_outfit
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME))

    report = audit(opt_in: true)
    assert_empty report.violations.map(&:to_s)
    present = report.present.map(&:id)
    %w[appimage-runtime libfuse squashfuse zstd zlib-appimage musl mimalloc gcc-runtime-alpine].each { |id| assert_includes present, id }
  end

  # ADR 111: the map says AppImage's runtime, and each library linked
  # into it that Outfit rules "both", is in an opt-in runtime alone, so a
  # default runtime that holds the program fails, whatever their licenses;
  # libfuse fails by Outfit's ruling on the LGPL.
  def test_a_default_runtime_that_holds_appimages_runtime_fails_by_the_map
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME))
    optin_only = audit.violations.select { |violation| violation.rule == "optin-only" }

    assert_equal %w[appimage-runtime gcc-runtime-alpine mimalloc musl squashfuse zlib-appimage zstd],
      optin_only.map { |violation| violation.message[/\A\S+/] }.sort
    assert_equal ["tools/appimage-runtime"], optin_only.map(&:path).uniq
    assert_includes optin_only.first.message, "only in the platform's opt-in runtime"
    assert_includes audit.violations.map(&:to_s),
      "policy: tools/appimage-runtime: libfuse is LGPL-2.1-only, which Outfit rules opt-in only, and this is a default runtime"
  end

  def test_a_default_runtime_without_appimages_runtime_has_no_optin_only_violation
    assert_empty audit.violations.select { |violation| violation.rule == "optin-only" }
  end

  # The same code in the launcher, the program an app's developer ships
  # as their own, fails.
  def test_libfuse_linked_into_the_launcher_fails
    write("launcher", Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "GCC: (Ubuntu 13.3.0) fuse: unsupported protocol version: "))

    assert_includes rules(audit), ["static-copyleft", "launcher"]
  end

  # An LGPL library linked into a component whose source Fledge does not
  # publish fails the policy.
  def test_an_lgpl_library_linked_into_a_component_whose_source_is_unpublished_fails
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map.fetch("components").find { |entry| entry.fetch("id") == "appimage-runtime" }.delete("source")
    path = File.join(@tree, "..", "#{File.basename(@tree)}-map.yml")
    File.write(path, map.to_yaml)
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME))

    report = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, map: path, fledge: "0.0.0", opt_in: true).call
    assert_includes report.violations.map { |violation| [violation.rule, violation.path] }, ["policy", "tools/appimage-runtime"]
  ensure
    FileUtils.rm_f(path) if path
  end

  # A component Outfit rules "opt-in only" is refused in an opt-in runtime
  # unless its source is published or in the runtime.
  def test_an_opt_in_only_component_whose_source_is_nowhere_fails
    add_component("lone", "license" => "LGPL-2.1-only", "files" => ["tools/lone"], "binaries" => ["tools/lone"])
    write("tools/lone", Binaries.elf(payload: "lone"))
    optin_outfit

    report = audit(opt_in: true, map: @map_path)

    assert_includes report.violations.map(&:to_s), "policy: tools/lone: lone is LGPL-2.1-only, which asks for its source, and needs a source pin in runtime/sources.yml or a folder of it in the runtime"
  end

  # What Outfit has not ruled on is allowed in no runtime, an opt-in one
  # included, and what it rules "opt-in only" in no default one, but for a
  # tool that only makes an app.
  def test_a_license_outfit_has_no_ruling_on_is_refused_in_every_runtime
    add_component("odd", "license" => "GPL-2.0-only", "files" => ["tools/odd"], "binaries" => ["tools/odd"], "source" => "libfuse")
    write("tools/odd", Binaries.elf(payload: "odd"))
    optin_outfit

    [audit(map: @map_path), audit(opt_in: true, map: @map_path)].each do |report|
      assert_includes report.violations.map(&:to_s), "policy: tools/odd: odd is GPL-2.0-only, which Outfit has no ruling on, and Fledge adds nothing under such a license"
    end
  end

  def test_a_tool_that_only_makes_an_app_may_be_in_a_default_runtime
    add_component("maker", "license" => "CPL-1.0", "files" => ["tools/maker"], "binaries" => ["tools/maker"], "source" => "libfuse", "tool_only" => "no app has it")
    add_component("keeper", "license" => "CPL-1.0", "files" => ["tools/keeper"], "binaries" => ["tools/keeper"], "source" => "libfuse")
    write("tools/maker", Binaries.elf(payload: "maker"))
    write("tools/keeper", Binaries.elf(payload: "keeper"))

    report = audit(map: @map_path)
    messages = report.violations.map(&:to_s)
    package = -> (sbom, name) { sbom.fetch("packages").find { |entry| entry.fetch("name") == name } }
    sbom = LicenseAudit::Spdx.new(report, commit: "5d14416a", created: Time.utc(2026, 11, 4)).to_h

    assert_includes messages, "policy: tools/keeper: keeper is CPL-1.0, which Outfit rules opt-in only, and this is a default runtime"
    refute(messages.any? { |message| message.include?("maker") }, messages.grep(/maker/).inspect)
    assert_includes package.call(sbom, "maker").fetch("comment"), Fledge::Sbom::TOOL_ONLY
    refute_includes package.call(sbom, "keeper").fetch("comment"), Fledge::Sbom::TOOL_ONLY
  end

  # What a default Windows runtime holds of NSIS: what every setup program
  # is made of, which any app may hold, and its compiler, the only tool a
  # default runtime may hold that no default app or installer may.
  def test_the_only_tool_kept_from_apps_that_a_default_runtime_may_hold_is_nsiss_compiler
    tools = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").select { |entry| entry["tool_only"] }

    assert_equal [["nsis", ["tools/nsis/Bin/makensis.exe"]]], tools.map { |entry| entry.values_at("id", "files") }
  end

  # An app copies notices/ whole, and a setup program begins with the stub.
  def test_a_default_windows_runtime_with_nsiss_lzma_stub_or_its_source_is_refused
    write("tools/nsis/Stubs/lzma_solid-x86-unicode", Binaries.pe(needed: %w[KERNEL32.dll]))
    write("tools/nsis/Stubs/bzip2_solid-x86-unicode", Binaries.pe(needed: %w[KERNEL32.dll]))
    write("notices/sources/nsis/nsis-src.tar.bz2", "NSIS's source")
    found = LicenseAudit.new(platform: "x64-mingw-ucrt", sources: @sources, tree: @tree, fledge: "0.0.0", readers: TestReaders.all).call
      .violations.select { |violation| violation.rule == "policy" }.map(&:to_s)

    assert_equal [
      "policy: notices/sources/nsis/nsis-src.tar.bz2: nsis-source is Zlib AND bzip2-1.0.6 AND CPL-1.0, which Outfit rules opt-in only, and this is a default runtime",
      "policy: tools/nsis/Stubs/lzma_solid-x86-unicode: nsis-lzma-stub is Zlib AND CPL-1.0, which Outfit rules opt-in only, and this is a default runtime",
    ], found.sort
  end

  # NSIS's LZMA module is under the Common Public License, which asks that
  # a binary say where its source is: NSIS ships only with its source
  # pinned, which Fledge publishes.
  def test_a_component_whose_license_asks_for_its_source_needs_its_source_published
    write("tools/nsis/Bin/makensis.exe", Binaries.elf(payload: "makensis"))
    map = YAML.safe_load_file(LicenseAudit::MAP)
    nsis = map.fetch("components").find { |entry| entry.fetch("id") == "nsis" }
    nsis["platforms"] << "x86_64-linux"
    path = File.join(@tree, "..", "#{File.basename(@tree)}-map.yml")
    File.write(path, map.to_yaml)
    published = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, map: path, fledge: "0.0.0").call
    assert_empty published.violations.map(&:to_s)

    nsis.delete("source")
    File.write(path, map.to_yaml)
    unpublished = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, map: path, fledge: "0.0.0").call
    assert_includes unpublished.violations.map { |violation| [violation.rule, violation.path] }, ["policy", "tools/nsis/Bin/makensis.exe"]
  ensure
    FileUtils.rm_f(path) if path
  end

  def test_a_library_neither_the_system_nor_the_runtime_provides_fails
    write("launcher", Binaries.elf(needed: %w[libreadline.so.8 libc.so.6]))

    assert_includes rules(audit), ["unresolved", "launcher"]
  end

  def test_a_component_whose_version_changed_fails
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME.sub("inflate #{ZLIB} ", "inflate 9.9 ")))

    assert_includes rules(audit), ["stale", "tools/appimage-runtime"]
  end

  # A pin's move rewrites the entries runtime/upstreams.yml names by id,
  # so an id names one entry: two builds of one component are two ids,
  # and a move of one cannot rewrite the other.
  def test_two_entries_of_one_id_are_refused
    components = [
      { "id" => "openssl", "platforms" => ["x86_64-linux"] },
      { "id" => "openssl", "platforms" => %w[x86_64-linux aarch64-linux] },
    ]

    error = assert_raises(ArgumentError) { LicenseAudit.entries({ "components" => components }, "x86_64-linux") }
    assert_includes error.message, "openssl"
  end

  def test_an_entry_describes_the_platforms_it_names
    components = [
      { "id" => "everywhere", "platforms" => %w[x86_64-linux aarch64-linux] },
      { "id" => "elsewhere", "platforms" => ["aarch64-linux"] },
    ]

    assert_equal %w[everywhere], LicenseAudit.entries({ "components" => components }, "x86_64-linux").map { |entry| entry.fetch("id") }
  end

  def test_each_entry_of_the_map_has_its_own_id
    ids = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").map { |entry| entry.fetch("id") }

    assert_equal [], ids.tally.select { |_id, count| count > 1 }.keys
  end

  # A gem's executables are in bin/ beside ruby; each belongs to its gem,
  # so its license is the gem's.
  def test_a_gems_executable_belongs_to_the_gem
    write_gem("rake", "13.3.1", ["MIT"], executables: ["rake"])
    write("bin/rake", "#!/usr/bin/env ruby\nload Gem.bin_path('rake', 'rake')\n")

    assert_equal "gem-rake-13.3.1", audit.owners.fetch("bin/rake").id
  end

  # A gem's .gem in the cache ships too, and can hold files Ruby did not
  # install into the gem's folder.
  def test_opt_in_text_inside_a_cached_gem_fails_unless_reviewed
    write_cached_gem("csv", "3.3.5", "lib/csv.rb" => "class CSV; end\n", "lib/borrowed.rb" => "# GNU General Public License\n")

    assert_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/borrowed.rb"]
    refute_includes rules(audit).map(&:last), "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/csv.rb"
  end

  # Such as the AppleDouble ._csv-3.3.5.gem macOS's tar adds beside a
  # file with extended attributes: the audit cannot see inside it, so it
  # must not pass it.
  def test_a_cached_gem_the_audit_cannot_read_fails
    write("lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem", "\x00\x05\x16\x07 not a tar".b)
    write("lib/ruby/gems/4.1.0+5/cache/._csv-3.3.5.gem", ("\x01" * 512).b)

    assert_includes rules(audit), ["unreadable", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem"]
    assert_includes rules(audit), ["unreadable", "lib/ruby/gems/4.1.0+5/cache/._csv-3.3.5.gem"]
  end

  def test_compiled_or_libxcrypt_code_inside_a_cached_gem_fails
    write_cached_gem("csv", "3.3.5", "lib/csv.so" => Binaries.elf(needed: %w[libc.so.6]), "lib/crypt.c" => "yescrypt-ROMhash")

    assert_includes rules(audit), ["unlisted-binary", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/csv.so"]
    assert_includes rules(audit), ["static-copyleft", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/crypt.c"]
  end

  def test_a_gem_under_the_gpl_fails
    write_gem("copyleft", "1.0.0", ["GPL-3.0-or-later"])

    assert_includes rules(audit), ["policy", "lib/ruby/gems/4.1.0+5/gems/copyleft-1.0.0/LICENSE.txt"]
  end

  def test_a_gem_that_declares_no_license_fails
    write_gem("mystery", "1.0.0", [])

    assert(audit.violations.any? { |violation| violation.message.include?("gem-mystery-1.0.0 is NOASSERTION") })
  end

  def test_text_that_names_a_opt_in_license_must_have_been_reviewed
    write("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/borrowed.rb", "# Licensed under the GNU General Public License, version 3.\n")

    assert_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/borrowed.rb"]
  end

  # The audit judges every component of a runtime by Outfit's rulings
  # (Fledge::LicensePolicy, test/license_policy_test.rb).
  def test_the_audit_judges_licenses_by_outfits_rulings
    assert_equal :both, LicenseAudit.ruling("Ruby OR BSD-2-Clause")
    assert_equal :opt_in_only, LicenseAudit.ruling("Zlib AND CPL-1.0")
    assert_nil LicenseAudit.ruling("AGPL-3.0-or-later")
  end

  # The macOS floor: every Mach-O in a macOS runtime, the launcher and bin/ruby
  # among them, runs on Fledge's oldest macOS, and the audit refuses a
  # runtime with one that says otherwise.
  def macos_floors(files)
    Dir.mktmpdir("macos-floor") do |tree|
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
        File.binwrite(File.join(tree, path), bytes)
      end
      LicenseAudit.new(platform: "arm64-darwin", tree:, fledge: "0.0.0", readers: TestReaders.all).call
        .violations.select { |violation| violation.rule == "macos-floor" }.map(&:to_s)
    end
  end

  def test_refuses_a_mach_o_that_needs_a_newer_macos_than_the_floor
    TestReaders.need(self, :macho)

    assert_empty macos_floors({ "launcher" => Binaries.macho, "bin/ruby" => Binaries.macho })
    assert_empty macos_floors({ "launcher" => Binaries.macho(minos: "15.0") }), "a file built for a macOS below the floor"
    %w[launcher bin/ruby lib/ruby/4.1.0+5/arm64-darwin23/a.bundle].each do |path|
      assert_equal ["macos-floor: #{path}: needs macOS 27.1, and Fledge's macOS apps run on macOS 26.0 and later"],
        macos_floors({ path => Binaries.macho(minos: "27.1") })
    end
  end

  def test_refuses_a_mach_o_that_names_no_macos_at_all
    TestReaders.need(self, :macho)

    assert_equal ["macos-floor: launcher: names no macOS it runs on, and Fledge's macOS apps run on macOS 26.0 and later"],
      macos_floors({ "launcher" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], platform: "ios") })
  end

  def test_reads_the_libraries_elf_pe_and_mach_o_files_need
    TestReaders.need(self, :elf, :macho, :pe)
    audit = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0", readers: TestReaders.all)
    found = audit.compiled({
      "a.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2]),
      "b.dll" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll],
        payload: '<dependentAssembly><assemblyIdentity type="win32" name="ruby_builtin_dlls" /></dependentAssembly>'),
      "c.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]),
      "d.a" => "!<arch>\nfoo.o/",
      "e.rb" => "puts 'MZ'\n",
    })

    assert_equal [:elf, %w[libc.so.6 libcrypt.so.2]], [found.fetch("a.so").format, found.fetch("a.so").needed]
    assert_equal [:pe, %w[KERNEL32.dll libgmp-10.dll], ["ruby_builtin_dlls"]], [
      found.fetch("b.dll").format,
      found.fetch("b.dll").needed.sort,
      found.fetch("b.dll").assemblies,
]
    assert_equal [:macho, %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]], [found.fetch("c.bundle").format, found.fetch("c.bundle").needed]
    assert_equal :archive, found.fetch("d.a").format
    refute found.key?("e.rb")
  end

  # Compiled code of a format no tool on the computer reads is still
  # compiled code: the audit says so, and fails, rather than pass it.
  def test_compiled_code_no_tool_here_reads_fails_the_audit
    readers = Fledge::Binary::Readers.new(commands: TestReaders.all.commands.slice(:elf), install: "Set FLEDGE_LLVM.")
    write("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/stray.bundle", Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))

    report = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0", readers:).call

    assert_includes rules(report), ["unreadable", "lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/stray.bundle"]
  end

  def test_writes_an_spdx_sbom_that_accounts_for_every_file_and_link
    report = audit
    sbom = LicenseAudit::Spdx.new(report, commit: "5d14416a", created: Time.utc(2026, 10, 26)).to_h
    files = sbom.fetch("files").to_h { |file| [file.fetch("fileName"), file] }
    launcher = files.fetch("./launcher").fetch("SPDXID")
    relationships = sbom.fetch("relationships").map { |relationship| relationship.values_at("spdxElementId", "relationshipType", "relatedSpdxElement") }

    assert_equal "SPDX-2.3", sbom.fetch("spdxVersion")
    assert_equal report.owners.keys.sort.map { |path| "./#{path}" }, files.keys
    assert(files.each_value.all? { |file| file.fetch("checksums").map { |checksum| checksum.fetch("algorithm") } == %w[SHA1 SHA256] })
    assert_includes relationships, [launcher, "DYNAMIC_LINK", "DocumentRef-outfit-ruby:SPDXRef-File-lib-libcrypt.so.2"]
    assert_includes relationships, [launcher, "STATIC_LINK", "SPDXRef-Package-gcc-runtime"]
  end

  # The notices list the runtime Fledge copied in, its third-party
  # components and Fledge's own files, and nothing of the app's own code
  # or of the gems its developer chose, whose licenses are the
  # developer's. So the heading names the runtime,
  # and the opening says what is not listed.
  def test_notices_say_they_list_the_runtime_and_not_the_apps_own_code_or_gems
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    text = LicenseAudit::Notices.new(audit_run.call, commit: "5d14416a", map: audit_run.map).text

    assert_equal "The Fledge runtime in this app", text.lines.first.chomp
    refute_includes text, "Third-party software in this app"
    introduction = text.split("COMPONENTS").first.tr("\n", " ")
    assert_includes introduction, "are not listed here: their licenses are for the app's developer to give."
    refute_includes introduction, "app/NOTICES.txt", "these notices are every app's, and a file of Fledge's app alone isn't in them"
    assert_match(/^This app was built with Fledge \(https:/, text, "installed.yml's delivery scripts find the notices by this line")
  end

  # Ruby's LEGAL and the license texts hold non-ASCII bytes, and a build
  # in a container has no locale, so Ruby's default external encoding is
  # US-ASCII there: the texts are read as UTF-8 whatever it is, as they
  # are written.
  def test_notices_read_license_texts_as_utf8_whatever_the_default_encoding
    write_gem("ghost", "1.0.0", ["MIT"])
    File.delete(File.join(@tree, "lib/ruby/gems/4.1.0+5/gems/ghost-1.0.0/LICENSE.txt"))
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    report = audit_run.call
    default = Encoding.default_external
    verbose = $VERBOSE
    $VERBOSE = nil
    Encoding.default_external = Encoding::US_ASCII
    begin
      notices = LicenseAudit::Notices.new(report, commit: "5d14416a", map: audit_run.map)
      text = notices.text

      assert_equal ["gem-ghost-1.0.0"], notices.missing
      assert_equal Encoding::UTF_8, text.encoding
      assert text.valid_encoding?
    ensure
      Encoding.default_external = default
      $VERBOSE = verbose
    end
  end

  def test_notices_name_fledges_own_files_and_their_source_and_the_license_text_of_each_component
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    notices = LicenseAudit::Notices.new(audit_run.call, commit: "5d14416a", map: audit_run.map)
    text = notices.text

    refute_includes text, "LIBRARIES UNDER THE GNU LESSER GENERAL PUBLIC LICENSE"
    assert_includes text, "FLEDGE'S OWN FILES"
    assert_includes text, "These files are Fledge's own work, copyright 2026 setdef, under the\nMIT License"
    assert_includes text, "=== fledge/LICENSE\n\nMIT License\n\nCopyright (c) 2026 setdef\n\nPermission is hereby granted"
    refute_includes text, "AGPL"
    assert_includes text, "https://github.com/setdef/Fledge/tree/5d14416a"
    assert_includes text, "License text: lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/LICENSE.txt"
    assert_empty notices.missing
  end

  # Every platform's notices name Fledge's own files and where their
  # source is, and none names a notice of changed programs: Fledge's
  # files are MIT, which asks for none.
  def test_every_platforms_notices_name_fledges_files_and_no_notice_of_changes
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    report = audit_run.call
    windows = LicenseAudit::Notices.new(report.with(platform: "x64-mingw-ucrt"), commit: "5d14416a", map: audit_run.map).text
    linux = LicenseAudit::Notices.new(report, commit: "5d14416a", map: audit_run.map).text

    [windows, linux].each do |text|
      assert_includes text, "rubygems/defaults/operating_system.rb\n\nTheir source is Fledge's"
      refute_includes text, "MODIFIED.txt"
    end
  end

  # A desktop runtime's first file of Fledge's is its launcher, which
  # fledge build renames for the app; a phone runtime has none, and the
  # app's host, which its developer builds, starts Ruby through Fledge's
  # embedding API.
  def test_only_a_desktops_notices_name_the_program_the_apps_user_runs
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    linux = LicenseAudit::Notices.new(audit_run.call, commit: "5d14416a", map: audit_run.map).text
    Dir.mktmpdir do |tree|
      FileUtils.mkdir_p([File.join(tree, "include"), File.join(tree, "lib/ruby/4.1.0+5/rubygems/defaults")])
      File.write(File.join(tree, "include/fledge_ruby.h"), "int fledge_ruby_run_app(void);\n")
      File.write(File.join(tree, "lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb"), "# Fledge's RubyGems defaults for a built app.\n")
      phone = LicenseAudit.new(platform: "android", tree:, fledge: "0.0.0")
      android = LicenseAudit::Notices.new(phone.call, commit: "5d14416a", map: phone.map).text

      assert_includes linux, "The program the\napp's user runs is the first, renamed for the app:\n\n  launcher\n"
      assert_includes android,
        "as fledge/LICENSE). The app's host,\nwhich its developer builds, starts Ruby through them:\n\n  include/fledge_ruby.h\n"
      refute_includes android, "user runs"
    end
  end

  # A runtime names no version of Fledge's, so a release's source bundle
  # is named with VERSION, and the notices say how to read it only where
  # one is named: a phone runtime ships nothing whose source a license
  # asks for, and a phone project's fledge.cfg names no version.
  def test_only_notices_that_name_a_source_bundle_say_how_to_read_its_version
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME))
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "5d14416a", opt_in: true)
    linux = LicenseAudit::Notices.new(audit_run.call, commit: "5d14416a", map: audit_run.map).text
    Dir.mktmpdir do |tree|
      FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+5/rubygems/defaults"))
      File.write(File.join(tree, "lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb"), "# Fledge's RubyGems defaults for a built app.\n")
      phone = LicenseAudit.new(platform: "android", tree:, fledge: "5d14416a")
      android = LicenseAudit::Notices.new(phone.call, commit: "5d14416a", map: phone.map).text

      assert_includes linux, "Where a file's name below says VERSION, read it as the version of a\nFledge release that publishes this runtime."
      assert_includes linux, "the first line of the app's\nfledge.cfg names its version."
      assert_includes linux, "  Version: 5d14416a\n"
      refute_includes android, "VERSION"
      assert_includes android, "https://github.com/setdef/Fledge/tree/5d14416a"
    end
  end

  def test_the_commit_that_builds_is_the_one_given_or_else_the_checkouts
    assert_equal "5d14416a", LicenseAudit.commit(env: { "FLEDGE_COMMIT" => "5d14416a" })
    assert_match(/\A\h{40}\z/, LicenseAudit.commit(env: {}))
    Dir.mktmpdir do |directory|
      error = assert_raises(RuntimeError) { LicenseAudit.commit(env: {}, root: File.join(directory, "absent")) }
      assert_includes error.message, "FLEDGE_COMMIT is not set"
    end
  end

  # Each Linux opt-in runtime's bundle holds, since libfuse is linked into
  # AppImage's runtime, the runtime's own source and libfuse's (LGPL-2.1,
  # section 6(a)), each with its license and how it was built.
  # Puts +content+ in the download cache +downloads+ as the file +name+,
  # where DownloadCache keeps it, under its SHA-256.
  def in_download_cache(downloads, name, content)
    folder = File.join(downloads, Digest::SHA256.hexdigest(content))
    FileUtils.mkdir_p(folder)
    File.binwrite(File.join(folder, name), content)
  end

  # A sources.yml in +directory+ that pins AppImage's runtime and libfuse
  # to small files already in its download cache, and the SourceBundle for
  # x86_64-linux that reads it.
  # An opt-in runtime's source bundle (ADR 111) is named for that
  # runtime, beside the default runtime's.
  def test_a_opt_in_runtimes_source_bundle_is_named_for_it
    Dir.mktmpdir do |directory|
      path = linux_bundle(directory, opt_in: true).write(directory, version: "0.0.0", runtime: @tree)

      assert_equal "fledge-runtime-0.0.0-x86_64-linux-optin-lgpl-sources.tar.gz", File.basename(path)
      unpacked = Fledge::Archive.unpack(path, into: File.join(directory, "unpacked"))
      assert_equal ["fledge-runtime-x86_64-linux-optin-lgpl-sources"], Dir.children(unpacked)
      readme = File.read(File.join(unpacked, "fledge-runtime-x86_64-linux-optin-lgpl-sources", "README.txt"))
      assert_includes readme, "beside its x86_64-linux opt-in\nruntime"
    end
  end

  # A default runtime has no AppImage runtime, so no source to publish:
  # its bundle has no components, and writes nothing.
  def test_a_default_linux_runtime_has_no_source_bundle
    Dir.mktmpdir do |directory|
      bundle = linux_bundle(directory)

      assert_empty bundle.components.map { |entry| entry.fetch("id") }
      assert_nil bundle.write(directory, version: "0.0.0", runtime: @tree)
      assert_nil bundle.copy_into(File.join(directory, "runtime"))
    end
  end

  def linux_bundle(directory, opt_in: false)
    downloads = File.join(directory, "downloads")
    pin = lambda do |name|
      in_download_cache(downloads, name, "pretend #{name}")
      { "url" => "https://example.com/#{name}", "sha256" => Digest::SHA256.hexdigest("pretend #{name}") }
    end
    sources = File.join(directory, "sources.yml")
    File.write(sources, {
      "appimage-runtime" => {
        "version" => "20251108",
        "commit" => "dd6cebedcbddde9c82f89b011e8e1d40b6e43868",
        "source" => pin.call("type2-runtime.tar.gz"),
      },
      "libfuse" => { "version" => "3.15.0", **pin.call("fuse-3.15.0.tar.xz") },
      "squashfuse" => { "version" => "9.9.9", "url" => "https://example.com/squashfuse-9.9.9.tar.gz", "sha256" => "1" * 64 },
      "appimage-zlib" => { "version" => "9.9", "url" => "https://example.com/zlib-9.9.tar.gz", "sha256" => "2" * 64 },
      "alpine-packages" => %w[gcc musl-dev zstd-static mimalloc2-dev meson samurai].to_h { |name| [name, "1.0-r0"] },
      "outfit" => YAML.safe_load_file(@sources).fetch("outfit"),
    }.to_yaml)
    LicenseAudit::SourceBundle.new(platform: "x86_64-linux", sources:, downloads:, opt_in:)
  end

  # The app carries the source of each component whose license asks for
  # it, in notices/sources/, which it copies from the runtime, so the
  # source offer does not depend on any host. The audit
  # accounts for every file there as that component's source, the SBOM
  # lists them, and NOTICES.txt says where they are.
  def test_the_runtime_carries_the_sources_in_its_notices_and_the_audit_accounts_for_them
    Dir.mktmpdir do |directory|
      assert_equal File.join(@tree, "notices/sources"), linux_bundle(directory, opt_in: true).copy_into(@tree)
    end
    optin_outfit
    write("tools/appimage-runtime", Binaries.elf(payload: APPIMAGE_RUNTIME))
    run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0", opt_in: true)
    report = run.call
    owners = report.owners.transform_values(&:id)

    assert_empty report.violations.map(&:to_s)
    assert_equal "appimage-runtime-source", owners.fetch("notices/sources/appimage-runtime/type2-runtime.tar.gz")
    assert_equal "libfuse-source", owners.fetch("notices/sources/libfuse/LGPL2.txt")
    sbom = LicenseAudit::Spdx.new(report, commit: "5d14416a", created: Time.utc(2026, 11, 4)).to_h
    assert_includes sbom.fetch("files").map { |file| file.fetch("fileName") }, "./notices/sources/libfuse/fuse-3.15.0.tar.xz"
    assert_equal ["libfuse (LGPL-2.1-only)"], Fledge::Sbom.new(JSON.generate(sbom), "the runtime", referred: File.read(File.join(@tree, "notices/outfit/sbom.spdx.json"))).opt_in_only.map(&:to_s)
    text = LicenseAudit::Notices.new(report, commit: "5d14416a", map: run.map).text
    published = text[/^SOURCE THAT FLEDGE PUBLISHES.*?(?=^LICENSE TEXTS)/m].to_s
    assert_includes published, "  notices/sources/appimage-runtime/\n"
    assert_includes published, "  notices/sources/libfuse/\n"
    refute_includes published, "source code, as"
  end

  # ARM64 Linux's opt-in runtime links glibc 2.28's start code, which has no
  # exception for linking, into the launcher and bin/ruby, so it holds the
  # source of both beside glibc's, which Outfit's ruby has, for a recipient
  # to link them again (LGPL-2.1, section 6(a)).
  def test_glibcs_start_code_in_an_opt_in_arm64_runtime_needs_the_source_of_the_programs_and_of_glibc
    arm_tree(opt_in: true)

    complete = audit_arm(opt_in: true)
    assert_empty complete.violations.map(&:to_s)
    assert_includes complete.present.map(&:id), "glibc-start"
    assert_equal %w[bin/ruby launcher], complete.embedded_in(complete.components.find { |component| component.id == "glibc-start" })

    FileUtils.rm_rf(File.join(@tree, "notices/sources/fledge-programs"))
    assert_includes audit_arm(opt_in: true).violations.map(&:to_s),
      "policy: bin/ruby: glibc-start is LGPL-2.1-or-later, which asks for its source, and needs a source pin in runtime/sources.yml or a folder of it in the runtime"

    arm_tree(opt_in: true)
    FileUtils.rm_rf(File.join(@tree, "notices/outfit/sources/glibc"))
    assert_equal %w[outfit-library policy], audit_arm(opt_in: true).violations.map(&:rule).uniq.sort
  end

  # A default runtime whose program was linked against an older glibc, as
  # ARM64's once was, holds that glibc's start code.
  def test_a_default_arm64_runtime_that_holds_an_older_glibcs_start_code_is_refused
    arm_tree(opt_in: false)
    write("launcher", Binaries.elf(needed: %w[libc.so.6], payload: "GCC: (GNU) 14.4.1"))

    assert_includes audit_arm(opt_in: false).violations.map(&:to_s),
      "policy: launcher: glibc-start is LGPL-2.1-or-later, which Outfit rules opt-in only, and this is a default runtime"
  end

  # The default runtime builds against glibc 2.39, whose start code has the
  # exception, and whose programs need a symbol of glibc 2.34's.
  def test_a_default_arm64_runtime_has_no_glibc_start_code_to_account_for
    arm_tree(opt_in: false)

    report = audit_arm(opt_in: false)

    assert_empty report.violations.map(&:to_s)
    refute_includes report.present.map(&:id), "glibc-start"
  end

  # ARM64's opt-in runtime carries the source of Fledge's launcher and
  # bin/ruby and how to build them again, and says so in the bundle.
  def test_the_opt_in_arm64_source_bundle_holds_the_launchers_source_and_how_to_link_it_again
    Dir.mktmpdir do |directory|
      linux_bundle(directory)
      bundle = LicenseAudit::SourceBundle.new(platform: "aarch64-linux", sources: File.join(directory, "sources.yml"),
        downloads: File.join(directory, "downloads"), opt_in: true)
      runtime = File.join(directory, "runtime")
      FileUtils.mkdir_p(File.join(runtime, "notices/outfit/sources/glibc"))
      File.write(File.join(runtime, "notices/outfit/sources/glibc/BUILD.txt"), "how bin/ruby was linked\n")
      bundle.copy_into(runtime)
      programs = File.join(runtime, "notices/sources/fledge-programs")
      build = File.read(File.join(programs, "BUILD.txt"))

      assert_path_exists File.join(programs, "launcher/linux.c")
      assert_path_exists File.join(programs, "LICENSE")
      assert_path_exists File.join(programs, "COPYING")
      assert_includes build, "launcher:  cc unix.o loaded_ruby.o"
      assert_includes build, "how to link the programs again with another glibc"
      assert_includes build, "-DFLEDGE_LIBRUBY=\\\"LIBRUBY\\\""
      assert_includes build, "-rpath,'$ORIGIN/../lib'"
    end
  end

  # No default runtime holds what only an opt-in one has: the source of
  # the launcher goes in the opt-in runtime's folder alone.
  def test_the_default_arm64_runtime_carries_no_launcher_source
    Dir.mktmpdir do |directory|
      sources = File.join(directory, "sources.yml")
      linux_bundle(directory)
      bundle = LicenseAudit::SourceBundle.new(platform: "aarch64-linux", sources:, downloads: File.join(directory, "downloads"))

      assert_empty bundle.own_sources
    end
  end

  # An ARM64 runtime's tree: the launcher, and bin/ruby which Fledge
  # replaces, and in an opt-in runtime Outfit's glibc source and the
  # source of both, which the build copies in.
  private def arm_tree(opt_in:)
    FileUtils.rm_rf(@tree)
    FileUtils.mkdir_p(@tree)
    linked = { needed: %w[libc.so.6], versions: opt_in ? [] : %w[GLIBC_2.34] }
    write("launcher", Binaries.elf(**linked, payload: "GCC: (GNU) 14.4.1"))
    write("bin/ruby", Binaries.elf(**linked, payload: "ruby: could not run GCC: (GNU) 14.4.1"))
    write("lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb", "# Fledge's RubyGems defaults for a built app.\n")
    write_gem("csv", "3.3.5", ["Ruby", "BSD-2-Clause"])
    return outfit(OUTFIT) unless opt_in

    start_code = { "id" => "glibc-start-aarch64", "name" => "glibc's start code", "license" => "LGPL-2.1-or-later", "linked" => ["bin/ruby"], "source" => "notices/sources/glibc/" }
    outfit(OUTFIT.merge("notices/sources/libxcrypt/BUILD.txt" => "x\n", "notices/sources/glibc/BUILD.txt" => "y\n"), components: [start_code])

    Dir.mktmpdir do |directory|
      linux_bundle(directory)
      LicenseAudit::SourceBundle.new(platform: "aarch64-linux", sources: File.join(directory, "sources.yml"), downloads: File.join(directory, "downloads"),
        opt_in: true).copy_into(@tree)
    end
  end

  private def audit_arm(opt_in:)
    LicenseAudit.new(platform: "aarch64-linux", sources: @sources, tree: @tree, fledge: "0.0.0", opt_in:).call
  end

  DESCRIPTION = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)\n"

  # RUBY_DESCRIPTION holds Ruby's words, copied out of its program, and
  # no app holds it, so it is Outfit's file, not Fledge's: the notices an
  # app carries name only the files of Fledge's that the app holds, the
  # program its user runs first, and docs/reference/licensing.md's sentence on
  # Fledge's own files, made from the same files, stays true.
  def test_the_rubys_description_is_outfits_and_not_among_fledges_own_files
    outfit(OUTFIT.merge("RUBY_DESCRIPTION" => DESCRIPTION))
    audit_run = LicenseAudit.new(platform: "x86_64-linux", sources: @sources, tree: @tree, fledge: "0.0.0")
    report = audit_run.call
    ours = LicenseAudit::Notices.new(report, commit: "5d14416a", map: audit_run.map).text[/^FLEDGE'S OWN FILES.*?(?=^Their source)/m].to_s

    assert_empty report.violations.map(&:to_s)
    assert report.vouched.key?("RUBY_DESCRIPTION")
    assert_equal %w[launcher lib/ruby/4.1.0+5/rubygems/defaults/operating_system.rb], ours.scan(/^  (\S+)$/).flatten
  end

  # The notices folder is audited too, but for the two files the audit
  # itself writes there: anything else in it belongs to a component.
  def test_a_file_in_the_notices_folder_that_no_component_owns_fails
    write("notices/NOTICES.txt", "The Fledge runtime in this app\n")
    write("notices/sbom.spdx.json", "{}\n")
    write("notices/sources/stray.txt", "hello\n")
    write("notices/extra.txt", "hello\n")
    found = rules(audit)

    assert_includes found, ["unaccounted", "notices/sources/stray.txt"]
    assert_includes found, ["unaccounted", "notices/extra.txt"]
    refute_includes found, ["unaccounted", "notices/NOTICES.txt"]
    refute_includes found, ["unaccounted", "notices/sbom.spdx.json"]
  end

  def test_the_source_bundle_holds_the_pinned_sources_their_licenses_and_how_they_were_built
    Dir.mktmpdir do |directory|
      bundle = linux_bundle(directory, opt_in: true)
      path = bundle.write(directory, version: "0.0.0", runtime: @tree)
      top = File.join(Fledge::Archive.unpack(path, into: File.join(directory, "unpacked")), "fledge-runtime-x86_64-linux-optin-lgpl-sources")
      runtime = File.join(directory, "runtime")
      bundle.copy_into(runtime)
      assert_equal Dir.glob("**/*", base: File.join(top, "sources")).sort, Dir.glob("**/*", base: File.join(runtime, "notices/sources")).sort

      assert_equal "pretend type2-runtime.tar.gz", File.read(File.join(top, "sources/appimage-runtime/type2-runtime.tar.gz"))
      assert_includes File.read(File.join(top, "sources/appimage-runtime/BUILD.txt")), "To replace it, build libfuse"
      assert_path_exists File.join(top, "sources/appimage-runtime/LICENSE")
      assert_equal "pretend fuse-3.15.0.tar.xz", File.read(File.join(top, "sources/libfuse/fuse-3.15.0.tar.xz"))
      assert_path_exists File.join(top, "sources/libfuse/LGPL2.txt")
      readme = File.read(File.join(top, "README.txt"))
      %w[appimage-runtime libfuse].each { |id| assert_includes readme, "  sources/#{id}/" }
    end
  end

  # Whoever rebuilds the AppImage's runtime with another libfuse follows
  # BUILD.txt, so it builds libfuse as the runtime's build does: as
  # libfuse released it, with no patch, looking for fusermount3 in
  # /usr/bin.
  def test_the_source_bundle_builds_libfuse_as_its_authors_released_it
    Dir.mktmpdir do |directory|
      path = linux_bundle(directory, opt_in: true).write(directory, version: "0.0.0", runtime: @tree)
      top = File.join(Fledge::Archive.unpack(path, into: File.join(directory, "unpacked")),
        "fledge-runtime-x86_64-linux-optin-lgpl-sources")
      runtime = File.read(File.join(top, "sources/appimage-runtime/BUILD.txt"))
      libfuse = File.read(File.join(top, "sources/libfuse/BUILD.txt"))

      refute_includes runtime, "patch -p1"
      assert_includes runtime, "--bindir=/usr/bin"
      refute_includes libfuse, "patch"
    end
  end

  # The tree, made aarch64 Linux's.
  def test_the_command_fails_on_a_violation_unless_it_was_expected
    write("launcher", Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34], payload: "GCC: (GNU) 14.4.1"))
    write("stray.txt", "hello\n")
    out = StringIO.new
    expect = File.join(@tree, "..", "#{File.basename(@tree)}-expect.yml")
    platform = ["--platform", "aarch64-linux", "--tree", @tree, "--version", "0.0.0"]
    File.write(expect, ["unaccounted: stray.txt"].to_yaml)

    assert_equal 1, LicenseAudit::CLI.new(platform, out:, pins: @sources).call
    assert_includes out.string, "VIOLATION: unaccounted: stray.txt"
    assert_equal 0, LicenseAudit::CLI.new([*platform, "--expect", expect], out: StringIO.new, pins: @sources).call
  ensure
    FileUtils.rm_f(expect)
  end
end
