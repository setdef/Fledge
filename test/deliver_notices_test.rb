# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../tasks/license_audit"

# .github/scripts/deliver-notices.sh, which installed.yml's delivery runs
# on a Linux app, holds the app to what its own runtime says it contains
# and names no library, platform, or release. So these tests build, for
# each Linux platform and each ruby its runtime may hold, the bill of
# materials and notices that runtime's build writes, from what
# runtime/licenses.yml says each holds (LicenseAudit.entries, and its
# outfit_lgpl for the libraries of Outfit's ruby), and lay out an app with
# what they promise. A change to the map, or to the words it writes, that
# the script no longer fits fails here, before a push, and not in the first
# run of installed.yml that meets it.
class DeliverNoticesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "deliver-notices.sh")
  MAP = YAML.safe_load_file(File.join(ROOT, "runtime", "licenses.yml"), aliases: true)
  SOURCES = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"), aliases: true)
  PLATFORMS = %w[x86_64-linux aarch64-linux].freeze

  # A package of Outfit's bill that is no library's, so that a bill without
  # a library still lists packages.
  OUTFIT_RUBY = { "SPDXID" => "SPDXRef-Package-ruby", "name" => "Ruby", "licenseConcluded" => "Ruby", "comment" => "Ships as: bin/ruby" }.freeze

  # What Outfit's release publishes for the libraries of its opt-in ruby.
  OUTFIT_BUNDLE = "https://github.com/outfit-rb/builds/releases/download/TAG/ruby-4.1.0.x86_64_linux_optin.lgpl-sources.tar.gz"

  # Each of the builds of Ruby a Linux runtime has had: Outfit's, with
  # either ruby, and the build of Fledge's own that an earlier release
  # carries, whose bill lists libxcrypt itself.
  APPS = PLATFORMS.flat_map do |platform|
    [[platform, "outfit", false], [platform, "outfit", true], [platform, "fledge", false]]
  end.freeze

  def setup
    @dir = Dir.mktmpdir("deliver-notices")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_an_app_holds_what_its_runtimes_bills_list
    APPS.each do |platform, build, copyleft|
      root = app(platform, build, copyleft)
      out, err, status = deliver(root, loading: libraries(platform, build, copyleft).map { |file| File.basename(file) })

      assert_predicate status, :success?, "#{[platform, build, copyleft]}: #{err}"
    end
  end

  def test_a_copyleft_runtime_on_outfits_ruby_holds_libraries_and_sources_the_default_runtime_does_not
    PLATFORMS.each do |platform|
      default = libraries(platform, "outfit", false)
      copyleft = libraries(platform, "outfit", true)

      assert_empty default, "#{platform}: the map says the default runtime contains an LGPL library"
      refute_empty copyleft, "#{platform}: the map says the copyleft runtime contains none"
    end
  end

  def test_an_app_with_a_library_its_bill_lists_loads_it_from_its_own_lib
    root = app("x86_64-linux", "outfit", true)
    file = libraries("x86_64-linux", "outfit", true).first
    out, err, status = deliver(root, loading: [File.basename(file)])

    assert_predicate status, :success?, err
    assert_includes out, "ok: the app holds #{file}, which notices/outfit/sbom.spdx.json lists"
    assert_includes out, "loads #{File.basename(file)} from the app"
  end

  def test_an_app_that_lacks_a_library_its_bill_lists_is_refused
    APPS.each do |platform, build, copyleft|
      libraries(platform, build, copyleft).each do |file|
        root = app(platform, build, copyleft)
        FileUtils.rm(File.join(root, file))

        assert_refused root, "the app has no #{file}", loading: [File.basename(file)]
      end
    end
  end

  def test_an_app_that_lacks_a_source_folder_its_bill_lists_is_refused
    APPS.each do |platform, build, copyleft|
      sources(platform, build, copyleft).each do |folder|
        root = app(platform, build, copyleft)
        FileUtils.rm_rf(File.join(root, folder))

        assert_refused root, "the app has no #{folder}/BUILD.txt", loading: libraries(platform, build, copyleft).map { |file| File.basename(file) }
      end
    end
  end

  def test_an_app_whose_source_folder_lacks_the_archive_its_build_txt_names_is_refused
    root = app("x86_64-linux", "outfit", true)
    folder = sources("x86_64-linux", "outfit", true).first
    FileUtils.rm(Dir.glob(File.join(root, folder, "*")).reject { |file| file.end_with?("BUILD.txt") })

    assert_refused root, "#{folder}/ holds no archive whose SHA-256 its BUILD.txt names", loading: ["libcrypt.so.2"]
  end

  def test_notices_that_do_not_say_a_library_is_replaceable_are_refused
    root = app("x86_64-linux", "outfit", true)
    file = libraries("x86_64-linux", "outfit", true).first
    notices = File.join(root, "notices", "outfit", "NOTICES.txt")
    File.binwrite(notices, File.binread(notices).sub("  #{file}\n", ""))

    assert_refused root, "notices/outfit/NOTICES.txt does not say #{file} is replaceable", loading: [File.basename(file)]
  end

  def test_notices_that_do_not_say_where_the_source_is_published_are_refused
    root = app("x86_64-linux", "outfit", true)
    notices = File.join(root, "notices", "outfit", "NOTICES.txt")
    File.binwrite(notices, File.binread(notices).gsub(/^.*lgpl-sources\.tar\.gz\n/, ""))

    assert_refused root, "notices/outfit/NOTICES.txt does not say where the source of its LGPL libraries is published", loading: ["libcrypt.so.2"]
  end

  def test_notices_that_do_not_name_a_source_folder_are_refused
    root = app("x86_64-linux", "outfit", true)
    folder = sources("x86_64-linux", "outfit", true).last
    notices = File.join(root, "notices", "outfit", "NOTICES.txt")
    File.binwrite(notices, File.binread(notices).sub("  #{folder.sub('outfit/', '')}/\n", ""))

    assert_refused root, "does not say the app holds #{folder.sub('outfit/', '')}/", loading: ["libcrypt.so.2"]
  end

  def test_a_bill_that_lists_an_lgpl_component_with_no_source_is_refused
    root = app("x86_64-linux", "outfit", true)
    bill = File.join(root, "notices", "outfit", "sbom.spdx.json")
    File.binwrite(bill, File.binread(bill).gsub("SPDXRef-Package-libxcrypt-source", "SPDXRef-Package-libxcrypt-sauce"))

    assert_refused root, "lists libxcrypt under LGPL-2.1-or-later, and no package for its source, libxcrypt-source", loading: ["libcrypt.so.2"]
  end

  def test_a_bill_that_refers_to_outfits_is_refused_when_the_app_holds_no_such_bill
    root = app("x86_64-linux", "outfit", true)
    FileUtils.rm(File.join(root, "notices", "outfit", "sbom.spdx.json"))

    assert_refused root, "the app has no notices/outfit/sbom.spdx.json", loading: ["libcrypt.so.2"]
  end

  def test_a_bill_that_lists_no_package_is_refused
    root = app("x86_64-linux", "outfit", false)
    File.binwrite(File.join(root, "notices", "sbom.spdx.json"), "{}\n")

    assert_refused root, "lists no package with a comment", loading: []
  end

  def test_a_library_that_loads_from_another_folder_is_refused
    root = app("x86_64-linux", "outfit", true)
    ldd = fake_ldd("\tlibcrypt.so.2 => /usr/lib/x86_64-linux-gnu/libcrypt.so.2 (0x00007f0000000000)\n")

    out, err, status = deliver(root, ldd:)

    refute_predicate status, :success?, out
    assert_includes err, "resolves libcrypt.so.2 to '/usr/lib/x86_64-linux-gnu/libcrypt.so.2', not the app's lib/libcrypt.so.2"
  end

  def test_a_library_that_no_program_loads_is_refused
    root = app("x86_64-linux", "outfit", true)

    assert_refused root, "no program of the app loads libcrypt.so.2", loading: []
  end

  private def assert_refused(root, message, loading:)
    out, err, status = deliver(root, loading:)

    refute_predicate status, :success?, out
    assert_includes err, message
  end

  # The libraries a runtime's bills list as files the app holds, as
  # paths in the app: what outfit_lgpl says of Outfit's ruby, and the
  # shared libraries under the LGPL that the map's entries for the
  # platform ship.
  private def libraries(platform, build, copyleft)
    fledge = entries(platform, build).select { |entry| entry.fetch("kind") == "shared_library" && entry.fetch("license").include?("LGPL") }
      .map { |entry| entry.fetch("ships")[%r{\Alib/[^ ,]*}] }
    [*fledge, *outfit_libraries(platform, build, copyleft).map { |library| library.fetch("file") }].compact
  end

  # The folders of source an app holds, as paths in the app.
  private def sources(platform, build, copyleft)
    fledge = entries(platform, build).select { |entry| entry.fetch("kind") == "source" }.map { |entry| entry.fetch("ships")[%r{\A(notices/sources/[^/]+)/}, 1] }
    outfit = outfit_libraries(platform, build, copyleft).map { |library| LicenseAudit::OutfitRuby.app_path(library.fetch("source")).chomp("/") }
    fledge + outfit
  end

  # The entries a bill lists with a comment on how each ships and the
  # script reads: the sources and libraries, and a library linked into
  # another file. The map's other entries, some of which a runtime leaves
  # out (libxcrypt's static archive), are not what it reads.
  private def bill_entries(platform, build)
    entries(platform, build).select do |entry|
      %w[source shared_library].include?(entry.fetch("kind")) || (entry.fetch("license").include?("LGPL") && entry.fetch("ships").start_with?("linked into"))
    end
  end

  private def entries(platform, build)
    sources = Marshal.load(Marshal.dump(SOURCES))
    sources["ruby"]["platforms"][platform]["build"] = build
    LicenseAudit.entries(MAP, sources, platform)
  end

  private def outfit_libraries(platform, build, copyleft)
    return [] unless build == "outfit"

    MAP.fetch("outfit_lgpl").fetch(platform).fetch(copyleft ? "optin" : "default")
  end

  # An app folder as a runtime's build leaves it, for the given runtime.
  private def app(platform, build, copyleft)
    root = File.join(@dir, "#{platform}-#{build}-#{copyleft}", "Hello-#{platform}")
    outfit = outfit_libraries(platform, build, copyleft)
    bundle = "https://github.com/setdef/Fledge/releases/download/vVERSION/#{LicenseAudit::Notices.source_bundle('VERSION', platform, copyleft:)}"
    write(root, "notices/sbom.spdx.json", bill(bill_entries(platform, build).map { |entry| package(entry) }, refers: build == "outfit"))
    write(root, "notices/NOTICES.txt", notices(libraries(platform, build, false), sources(platform, build, false), bundle))
    if build == "outfit"
      write(root, "notices/outfit/sbom.spdx.json", bill([OUTFIT_RUBY, *outfit.flat_map { |library| outfit_packages(library) }]))
      write(root, "notices/outfit/NOTICES.txt", notices(outfit.map { |library| library.fetch("file") }, outfit.map { |library| library.fetch("source").chomp("/") }, (OUTFIT_BUNDLE unless outfit.empty?)))
    end
    (libraries(platform, build, copyleft) + ["launcher", "bin/ruby", "lib/libruby.so.4.1.0"]).each { |file| write(root, file, "x\n") }
    sources(platform, build, copyleft).each { |folder| source_folder(root, folder) }
    root
  end

  private def package(entry)
    {
"SPDXID" => "SPDXRef-Package-#{entry.fetch('id')}",
"name" => entry.fetch("name"),
"versionInfo" => entry.fetch("version").to_s,
"licenseConcluded" => entry.fetch("license"),
"comment" => "Ships as: #{entry.fetch('ships')}",
}
  end

  private def outfit_packages(library)
    id = library.fetch("name")
    [
      {
"SPDXID" => "SPDXRef-Package-#{id}",
"name" => "#{id}, which backs String#crypt",
"licenseConcluded" => library.fetch("license"),
"comment" => "Ships as: #{library.fetch('file')}, a shared library bin/ruby and lib/libruby.so load when they start",
},
      {
"SPDXID" => "SPDXRef-Package-#{id}-source",
"name" => "#{id}'s source code",
"licenseConcluded" => library.fetch("license"),
"comment" => "Ships as: #{library.fetch('source')}, in every app",
},
    ]
  end

  # The text of a bill as the license audit writes it: JSON with each
  # package's keys on lines of their own, and the files and the
  # relationships after the packages.
  private def bill(packages, refers: false)
    document = { "spdxVersion" => "SPDX-2.3", "SPDXID" => "SPDXRef-DOCUMENT" }
    document["externalDocumentRefs"] = [{ "externalDocumentId" => "DocumentRef-outfit-ruby", "spdxDocument" => "https://example.invalid/ruby" }] if refers
    document["packages"] = packages
    document["files"] = [{ "SPDXID" => "SPDXRef-File-launcher", "fileName" => "./launcher", "comment" => "a file's comment is not a package's" }]
    JSON.pretty_generate(document)
  end

  # NOTICES.txt as its LGPL sections read: each library file and each
  # folder of source on a line of its own, and the line that says where
  # the source is published.
  private def notices(files, folders, bundle)
    lines = ["This app was built with Fledge", *files.map { |file| "  #{file}" }, *folders.map { |folder| "  #{folder.sub('outfit/', '')}/" }]
    lines << "  #{bundle}" if bundle && (files.any? || folders.any?)
    lines.join("\n") << "\n"
  end

  private def source_folder(root, folder)
    archive = "#{File.basename(folder)}-1.0.tar.xz"
    write(root, "#{folder}/#{archive}", "the source of #{folder}\n")
    write(root, "#{folder}/BUILD.txt", "#{Digest::SHA256.hexdigest("the source of #{folder}\n")}  #{archive}\n")
  end

  private def write(root, path, text)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.binwrite(File.join(root, path), text)
  end

  # A stand-in for ldd that prints +output+ for any program, since a
  # fixture's files are not ELF files and these tests run where ldd is not.
  private def fake_ldd(output)
    path = File.join(@dir, "ldd")
    File.binwrite(path, "#!/bin/sh\nprintf '%s' '#{output}'\n")
    File.chmod(0o755, path)
    path
  end

  private def deliver(root, loading: nil, ldd: nil)
    ldd ||= fake_ldd(loading.map { |soname| "\t#{soname} => #{root}/lib/#{soname} (0x00007f0000000000)\n" }.join)
    Open3.capture3({ "LDD" => ldd }, "sh", SCRIPT, root, File.join(root, "launcher"))
  end
end
