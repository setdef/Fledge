# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/assembly"

# No app, installer, package, or phone's project of a project that hasn't
# chosen opt-in-components holds what only an opt-in may bring (ADR 111,
# Fledge::DefaultContents), on any platform, whatever the runtime holds and
# with nothing listed by name: each test plants a fault in a fake runtime,
# and builds.
class DefaultContentsTest < Minitest::Test
  MAKENSIS = "the bytes of NSIS's compiler"
  OPT_IN = "accept-additional-license-obligations { opt-in-components }\n"

  # Each way a runtime may break the rule, by what the refusal says of it.
  FAULTS = {
    "holds libfuse (LGPL-2.1-only), which Outfit doesn't rule \"both\"" => [FakeRuntime.sbom("libfuse, which mounts" => "LGPL-2.1-only")],
    "holds libfuse (LGPL-2.1-only AND LicenseRef-new), which Outfit doesn't rule \"both\"" => [FakeRuntime.sbom("libfuse" => "LGPL-2.1-only AND LicenseRef-new")],
    "holds new (LicenseRef-new), which Outfit doesn't rule \"both\"" => [FakeRuntime.sbom("new, which nobody ruled on" => "LicenseRef-new")],
    "holds libxcrypt (LGPL-2.1-or-later), which Outfit doesn't rule \"both\"" =>
      [FakeRuntime.sbom_beside_outfits("Fledge" => "MIT"), FakeRuntime.outfit_sbom("libxcrypt, which backs" => "LGPL-2.1-or-later")],
    "comes from an opt-in runtime" => [FakeRuntime.sbom({ "Fledge" => "MIT" }, "fledge-runtime-x86_64-linux-optin")],
  }.freeze

  # A console app that asks for every package, and a windowed one that asks
  # for every installer a project gets without the opt-in.
  PROJECTS = [
    <<~KDL,
      version "1.0"
      license "MIT"
      description "Says hi"
      publisher "Example"
      packages {
          rubygems "hello"
          pypi "hello"
          npm "hello" { platforms "x86_64-linux"; }
      }
    KDL
    "kind windowed\nidentifier \"com.example.Hello\"\ninstallers dmg nsis msix deb\nwindows { msix publisher=\"CN=Example\" }\n",
  ].freeze

  def setup
    @dir = Dir.mktmpdir("default-contents")
    @out = File.join(@dir, "dist")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def project(config)
    root = FakeApp.write(@dir)
    File.write(File.join(root, "fledge.kdl"), config)
    Fledge::App.at(root)
  end

  def desktop(platform, extra, config)
    Fledge::Assembly.new(app: project(config), platform:, runtime: FakeRuntime.write(@dir, platform, extra:), out: @out).call
  end

  def left = Dir.children(@out) - [Fledge::CacheTag::FILE]

  # The archive, the installers, and the packages are all written from the
  # app's folder, so a refusal before the first of them leaves none.
  def test_no_desktop_app_installer_or_package_holds_what_only_an_opt_in_may_bring
    Fledge::Platform.names.product(PROJECTS).zip(FAULTS.cycle) do |(name, config), (fault, extra)|
      error = assert_raises(Fledge::Error, "#{name}: #{fault}") { desktop(Fledge::Platform.find(name), extra, config) }

      assert_includes error.message, "#{fault}, and fledge.kdl doesn't choose opt-in-components"
      assert_empty left, name
    end
  end

  def test_no_phones_project_holds_what_only_an_opt_in_may_bring
    app = project("identifier \"com.example.Hello\"\n")
    (Fledge::MobilePlatform.names * FAULTS.size).zip(FAULTS.cycle) do |name, (fault, extra)|
      phone = Fledge::MobilePlatform.find(name)
      runtime = FakeRuntime.write_mobile(@dir, phone, extra:)

      error = assert_raises(Fledge::Error, "#{name}: #{fault}") { Fledge::MobileProject.for(phone).new(app:, runtime:, out: @out).call }

      assert_includes error.message, "#{fault}, and fledge.kdl doesn't choose opt-in-components"
      assert_empty left, name
    end
  end

  # NSIS's compiler, which a default Windows runtime holds for fledge build
  # to run, may not reach an app under any name: here the runtime has a copy
  # outside its tools folder.
  def test_no_app_holds_a_file_of_a_tool_that_only_makes_an_app
    error = assert_raises(Fledge::Error) { desktop(AssemblyHelpers::LINUX, [tool_sbom, Fledge::Entry.file("lib/renamed.bin", MAKENSIS)], "") }

    assert_includes error.message, "holds lib/renamed.bin, a file of a tool that only makes an app"
    assert_empty left
  end

  # A tool that only makes an app may be under a license Outfit rules
  # "opt-in only" in a default runtime (runtime/licenses.yml's tool_only),
  # because no app gets it: each of its files is in the runtime's tools
  # folder, which no app gets (Fledge::Assembly::RuntimeFolder).
  def test_every_tool_the_map_says_only_makes_an_app_is_in_the_folder_no_app_gets
    map = YAML.safe_load_file(File.expand_path("../runtime/licenses.yml", __dir__))
    files = map.fetch("components").select { |entry| entry["tool_only"] }.flat_map { |entry| Array(entry.fetch("files")) }

    refute_empty files
    assert_empty files.grep_v(%r{\A#{Fledge::Assembly::TOOLS}/})
  end

  # What is added to the app after its runtime is held to the same rule.
  def test_no_app_gets_such_a_tool_from_what_the_build_adds
    runtime = FakeRuntime.write(@dir, AssemblyHelpers::LINUX, extra: [tool_sbom])
    build = Fledge::Assembly.new(app: project(""), platform: AssemblyHelpers::LINUX, runtime:, out: @out, files: [Fledge::Entry.file("lib/added.bin", MAKENSIS)])

    assert_includes assert_raises(Fledge::Error) { build.call }.message, "holds lib/added.bin, a file of a tool that only makes an app"
    assert_empty left
  end

  # A runtime may hold the tool, and an app built on it doesn't.
  def test_a_tool_that_stays_out_of_the_app_is_no_fault
    skip "a Unix app's archive is packed on macOS or Linux" if Gem.win_platform?

    assert_path_exists desktop(AssemblyHelpers::LINUX, [tool_sbom, Fledge::Entry.file("tools/nsis/Bin/makensis.exe", MAKENSIS)], "")
    refute_path_exists File.join(@out, "Hello-x86_64-linux", "tools")
  end

  def test_an_app_whose_project_opts_in_may_hold_them
    skip "a Unix app's archive is packed on macOS or Linux" if Gem.win_platform?

    FAULTS.each_value { |extra| assert_path_exists desktop(AssemblyHelpers::LINUX, extra, OPT_IN) }
  end

  # What a runtime holds is what its bill of materials says, so one without
  # a bill makes no app.
  def test_a_folder_with_no_bill_of_materials_is_refused
    error = assert_raises(Fledge::Error) { Fledge::DefaultContents.check(@dir, opt_in: false) }

    assert_equal "#{@dir} holds no notices/sbom.spdx.json, which says what its runtime holds", error.message
  end

  # A runtime's bill that lists makensis as the audit writes it.
  private def tool_sbom
    package = { "SPDXID" => "SPDXRef-Package-nsis", "name" => "NSIS's compiler", "licenseConcluded" => "Zlib AND CPL-1.0", "comment" => "It is #{Fledge::Sbom::TOOL_ONLY}" }
    sum = { "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(MAKENSIS) }
    file = { "SPDXID" => "SPDXRef-File-1", "fileName" => "./tools/nsis/Bin/makensis.exe", "checksums" => [sum] }
    contains = { "spdxElementId" => "SPDXRef-Package-nsis", "relationshipType" => "CONTAINS", "relatedSpdxElement" => "SPDXRef-File-1" }
    Fledge::Entry.file(Fledge::Sbom::PATH, JSON.generate("packages" => [package], "files" => [file], "relationships" => [contains]))
  end
end
