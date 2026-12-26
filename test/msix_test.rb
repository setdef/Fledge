# frozen_string_literal: true

require_relative "test_helper"
require "rexml/document"

# Fledge::Msix: the manifest, and what goes into the package it gives a
# writer. test/msix_package_test.rb covers Fledge's writer.
# test/integration/msix_test.rb has the Windows SDK's MakeAppx pack one
# on Windows.
class MsixTest < Minitest::Test
  X64 = Fledge::Platform.find("x64-mingw-ucrt")
  ARM64 = Fledge::Platform.find("aarch64-mingw-ucrt")
  PUBLISHER = "CN=Example, O=Example, C=US"
  UNSIGNED_PUBLISHER = "#{PUBLISHER}, OID.2.25.311729368913984317654407730594956997722=1"
  SIGNER = Struct.new(:signed) { def sign(path) = signed << path }

  def setup
    @dist = Dir.mktmpdir("msix-test")
    @folder = File.join(@dist, "My App-x64-mingw-ucrt")
    [
      Fledge::Entry.file("My App.exe", "MZ", mode: 0o755),
      Fledge::Entry.file("fledge.cfg", "# Written by fledge build\nentry = main.rb\nidentifier = com.example.MyApp\n"),
      Fledge::Entry.file("app/main.rb", "puts 1\n"),
      Fledge::Entry.file("ruby/bin/x64-ucrt-ruby410.dll", "MZ"),
      Fledge::Entry.file("icons/app-44.png", "png"),
      Fledge::Entry.file("icons/app-50.png", "png"),
      Fledge::Entry.file("icons/app-150.png", "png"),
    ].each { |entry| entry.write_into(@folder) }
    @icon = Fledge::Icon.new(base: File.join(@folder, "icons", "app"), name: "icons/app")
  end

  def teardown
    FileUtils.rm_rf(@dist)
  end

  def identity(name: "My App", publisher: "Example, Inc.", version: "1.2.3.pre.4", identifier: "com.example.MyApp", icon: @icon, description: nil,
    file_associations: []
  )
    Fledge::Identity.new(name:, kind: "windowed", identifier:, version:, publisher:, copyright: nil, icon:, description:,
      long_description: nil, homepage: nil, file_associations:)
  end

  def windows(msix_name: nil, msix_publisher: PUBLISHER, msix_dependencies: [], msix_allow_unsigned: true)
    Fledge::Config::Windows.new(msix_name:, msix_publisher:, msix_dependencies:, msix_allow_unsigned:, visual_c_runtime: nil)
  end

  # A writer that keeps what it was given to pack, and writes nothing
  # but the file.
  class Writer
    attr_reader :files, :mapping

    def pack(files, to:, work:)
      @files = files.to_h { |path, source| [path, source.start_with?(work) ? File.binread(source) : source] }
      @mapping = Fledge::Msix::MakeAppx.new({}).mapping(files)
      File.write(to, "packed")
    end
  end

  def msix(identity: self.identity, windows: self.windows, platform: X64, signing: nil, writer: Writer.new)
    Fledge::Msix.new(identity:, windows:, folder: @folder, platform:, to: "#{@folder}.msix", signing:, writer:)
  end

  def manifest(**) = REXML::Document.new(msix(**).manifest)

  def first(document, path) = REXML::XPath.first(document, path, Fledge::Msix::NAMESPACES.transform_keys { |key| key.delete_prefix("xmlns").delete_prefix(":").then { |prefix| prefix.empty? ? "m" : prefix } })

  # Partner Center's Package/Identity/Name and Publisher, or the
  # identifier, with the Store's version: three numbers and a 0, which
  # the Store keeps for itself.
  def test_the_identity_is_the_packages
    identity = first(manifest, "/m:Package/m:Identity")

    assert_equal ["com.example.MyApp", UNSIGNED_PUBLISHER, "1.2.3.0", "x64"], %w[Name Publisher Version ProcessorArchitecture].map { |key| identity.attributes[key] }
    named = first(manifest(windows: windows(msix_name: "12345Example.MyApp"), platform: ARM64), "/m:Package/m:Identity")
    assert_equal %w[12345Example.MyApp arm64], [named.attributes["Name"], named.attributes["ProcessorArchitecture"]]
    { "7" => "7.0.0.0", "3.4rc1" => "3.4.0.0" }.each do |version, expected|
      assert_equal expected, first(manifest(identity: identity(version:)), "/m:Package/m:Identity").attributes["Version"], version
    end
  end

  # Microsoft's "Run unsigned packages" says an unsigned package must
  # carry the OID in its Identity's Publisher, or Windows will not
  # register it. A package Fledge signs keeps its certificate's subject,
  # which Windows requires the Publisher to equal, and so does one that
  # the developer says will be signed after the build or by the Store.
  def test_an_unsigned_package_carries_the_oid_microsoft_requires_of_it
    publisher = -> (**options) { first(manifest(**options), "/m:Package/m:Identity").attributes["Publisher"] }

    assert_equal UNSIGNED_PUBLISHER, publisher.call
    assert_equal PUBLISHER, publisher.call(signing: SIGNER.new([]))
    assert_equal PUBLISHER, publisher.call(windows: windows(msix_allow_unsigned: false))
  end

  # A desktop app packaged by hand, as Microsoft's "Generating MSIX
  # package components" describes one: full trust, for Windows.Desktop,
  # with the logos its manifest must name.
  def test_it_is_a_full_trust_desktop_app
    document = manifest(identity: identity(description: "Says <hello> & more"))

    assert_equal ["My App", "Example, Inc.", "Says <hello> & more", "Assets\\StoreLogo.png"],
      %w[DisplayName PublisherDisplayName Description Logo].map { |key| first(document, "/m:Package/m:Properties/m:#{key}").text }
    family = first(document, "/m:Package/m:Dependencies/m:TargetDeviceFamily")
    assert_equal %w[Windows.Desktop 10.0.22000.0 10.0.26100.0], %w[Name MinVersion MaxVersionTested].map { |key| family.attributes[key] }
    assert_equal "runFullTrust", first(document, "/m:Package/m:Capabilities/rescap:Capability").attributes["Name"]
    assert_equal "en-us", first(document, "/m:Package/m:Resources/m:Resource").attributes["Language"]
    application = first(document, "/m:Package/m:Applications/m:Application")
    assert_equal ["App", "My App.exe", "Windows.FullTrustApplication"], %w[Id Executable EntryPoint].map { |key| application.attributes[key] }
    visual = first(document, "/m:Package/m:Applications/m:Application/uap:VisualElements")
    assert_equal ["My App", "Says <hello> & more", "transparent", "Assets\\Square150x150Logo.png", "Assets\\Square44x44Logo.png"],
      %w[DisplayName Description BackgroundColor Square150x150Logo Square44x44Logo].map { |key| visual.attributes[key] }
    assert_equal "My App", first(manifest, "/m:Package/m:Applications/m:Application/uap:VisualElements").attributes["Description"]
  end

  # Each extension the app opens is offered in its "Open with",
  # by a file type association named in lower case; folders and MIME
  # types alone have no place in a package.
  def test_the_extensions_it_opens_are_file_type_associations
    associations = [
      Fledge::Config::FileAssociation.new(name: "My Report", role: "editor", extensions: %w[myreport MyRep], mime_types: [], content_types: [], folders: false, defines_type: false),
      Fledge::Config::FileAssociation.new(name: "Folder", role: "viewer", extensions: [], mime_types: [], content_types: [], folders: true, defines_type: false),
      Fledge::Config::FileAssociation.new(name: "my report!", role: "viewer", extensions: ["old"], mime_types: [], content_types: [], folders: false, defines_type: false),
      Fledge::Config::FileAssociation.new(name: "Text", role: "viewer", extensions: [], mime_types: ["text/plain"], content_types: [], folders: false, defines_type: false),
    ]
    document = manifest(identity: identity(file_associations: associations))
    found = REXML::XPath.match(document, "//uap:FileTypeAssociation", "uap" => Fledge::Msix::NAMESPACES.fetch("xmlns:uap")).map do |element|
      [element.attributes["Name"], element.elements["uap:DisplayName"].text, element.get_elements("uap:SupportedFileTypes/uap:FileType").map(&:text)]
    end

    assert_equal [["myreport", "My Report", %w[.myreport .myrep]], ["myreport2", "my report!", [".old"]]], found
    assert_equal "windows.fileTypeAssociation", first(document, "//uap:Extension").attributes["Category"]
    assert_nil first(manifest, "//m:Extensions")
  end

  # A writer gets every file of the folder at its path, with the manifest,
  # the logos, and a fledge.cfg with no identifier, so that the launcher
  # leaves the process the package's own AppUserModelID.
  def test_the_package_holds_the_folder_with_the_manifest_and_the_logos
    writer = Writer.new

    assert_equal "#{@folder}.msix", msix(writer:).write
    assert_equal msix.manifest, writer.files.fetch("AppxManifest.xml")
    assert_equal "# Written by fledge build\nentry = main.rb\n", writer.files.fetch("fledge.cfg")
    assert_equal ["#{@icon.base}-44.png", "#{@icon.base}-50.png", "#{@icon.base}-150.png"],
      %w[Square44x44Logo StoreLogo Square150x150Logo].map { |name| writer.files.fetch("Assets/#{name}.png") }
    assert_equal File.join(@folder, "ruby/bin/x64-ucrt-ruby410.dll"), writer.files.fetch("ruby/bin/x64-ucrt-ruby410.dll")
    assert_equal "[main]\nentry = a.rb\n[gui]\nentry = b.rb\n",
      Fledge::Msix.packaged_config("[main]\nentry = a.rb\nidentifier = com.example.A\n[gui]\nentry = b.rb\nidentifier = com.example.B\n")
  end

  # MakeAppx takes each file of the package from a mapping file.
  def test_makeappx_takes_a_mapping_of_the_package
    writer = Writer.new
    msix(writer:).write
    lines = writer.mapping.split("\r\n")
    host = -> (path) { Fledge::Nsis.host_path(path) }

    assert_equal "[Files]", lines.first
    assert_includes lines, %("#{host.("#{@icon.base}-44.png")}" "Assets\\Square44x44Logo.png")
    assert_includes lines, %("#{host.(File.join(@folder, 'My App.exe'))}" "My App.exe")
    assert_equal 1, lines.count { |line| line.end_with?(%("fledge.cfg")) }
  end

  def test_a_package_is_signed_once_it_is_written
    signer = SIGNER.new([])

    msix(signing: signer).write

    assert_equal ["#{@folder}.msix"], signer.signed
  end

  # An app whose gems need Microsoft's Visual C++ runtime and carry none
  # of it (visual_c_runtime: central, which fledge.cfg's
  # visual_c_runtime records) depends on Microsoft's framework package
  # of the runtime, which Windows installs with the package. In the
  # package the DLLs come from that framework package, not System32, so
  # the packaged fledge.cfg names none for the launcher to look for.
  def test_an_app_that_assumes_the_visual_c_runtime_depends_on_its_framework_package
    assert_nil first(manifest, "//m:PackageDependency")

    File.binwrite(File.join(@folder, "fledge.cfg"), "entry = main.rb\nvisual_c_runtime = msvcp140.dll vcruntime140.dll\n")
    dependencies = first(manifest, "/m:Package/m:Dependencies").elements.to_a

    assert_equal %w[TargetDeviceFamily PackageDependency], dependencies.map(&:name)
    assert_equal ["Microsoft.VCLibs.140.00.UWPDesktop", "14.0.24217.0", "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"],
      %w[Name MinVersion Publisher].map { |key| dependencies.last.attributes[key] }
    assert_equal "entry = main.rb\n", Fledge::Msix.packaged_config(File.binread(File.join(@folder, "fledge.cfg")))
  end

  APP_RUNTIME = Fledge::Config::Windows::Dependency.new(name: "Microsoft.WindowsAppRuntime.2", min_version: "2.7.0.0",
    publisher: "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US")

  # A framework package the developer names, such as the Windows App
  # Runtime, is a PackageDependency as Microsoft's schema writes one,
  # after the Visual C++ runtime's when the app needs it too.
  def test_the_framework_packages_the_developer_names_are_dependencies
    extra = Fledge::Config::Windows::Dependency.new(name: "Example.Framework", publisher: "CN=Example & Co", min_version: "1.0.0.0")
    File.binwrite(File.join(@folder, "fledge.cfg"), "entry = main.rb\nvisual_c_runtime = msvcp140.dll\n")
    dependencies = first(manifest(windows: windows(msix_dependencies: [APP_RUNTIME, extra])), "/m:Package/m:Dependencies").elements.to_a

    assert_equal %w[TargetDeviceFamily PackageDependency PackageDependency PackageDependency], dependencies.map(&:name)
    assert_equal [
      ["Microsoft.VCLibs.140.00.UWPDesktop", "14.0.24217.0"], ["Microsoft.WindowsAppRuntime.2", "2.7.0.0"], ["Example.Framework", "1.0.0.0"]
    ], dependencies.drop(1).map { |element| %w[Name MinVersion].map { |key| element.attributes[key] } }
    assert_equal ["CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US", "CN=Example & Co"],
      dependencies.drop(2).map { |element| element.attributes["Publisher"] }
  end

  # A manifest may name a dependency once, so one the developer lists
  # by the name of the Visual C++ runtime's takes its place.
  def test_a_framework_package_the_developer_names_replaces_the_one_fledge_would_write
    File.binwrite(File.join(@folder, "fledge.cfg"), "entry = main.rb\nvisual_c_runtime = msvcp140.dll\n")
    newer = Fledge::Config::Windows::Dependency.new(name: Fledge::Msix::VISUAL_C_RUNTIME.fetch("Name"), min_version: "14.40.0.0",
      publisher: Fledge::Msix::VISUAL_C_RUNTIME.fetch("Publisher"))
    dependencies = first(manifest(windows: windows(msix_dependencies: [newer])), "/m:Package/m:Dependencies").elements.to_a

    assert_equal [["Microsoft.VCLibs.140.00.UWPDesktop", "14.40.0.0"]],
      dependencies.drop(1).map { |element| %w[Name MinVersion].map { |key| element.attributes[key] } }
  end

  def test_it_says_what_a_package_needs
    {
      -> { msix(identity: identity(icon: nil)).manifest } => /an msix installer needs fledge\.kdl's icon\. An MSIX package takes one PNG of each size, -44, -50, -150/,
      -> { msix(windows: nil).manifest } => /needs a publisher= on fledge\.kdl's msix node, such as windows \{ msix publisher="CN=Example" \}/,
      -> { msix(identity: identity(publisher: nil)).manifest } => /needs a publisher to show/,
      -> { msix(identity: identity(identifier: "com.example.#{'a' * 40}")).manifest } => /cannot name an MSIX package.*give fledge\.kdl's msix node a name=/,
      -> { msix(platform: Fledge::Platform.find("x86_64-linux")).manifest } => /an msix installer is for Windows/,
      -> { msix(identity: identity(version: "1.70000")).manifest } => /larger than Windows' version numbers hold/,
    }.each do |build, message|
      assert_match message, assert_raises(Fledge::Error) { build.call }.message
    end
    File.delete("#{@icon.base}-50.png")
    assert_match(%r{icons/app-50\.png does not exist}, assert_raises(Fledge::Error) { msix.manifest }.message)
  end

  # Without MakeAppx on PATH or in a Windows SDK, the build says how to
  # get it, and leaves no package behind.
  def test_it_needs_makeappx
    File.write("#{@folder}.msix", "old")
    makeappx = Fledge::Msix::MakeAppx.new({ "PATH" => "", "ProgramFiles(x86)" => @dist })
    error = assert_raises(Fledge::Error) { msix(writer: makeappx).write }

    assert_match(/\Aan msix installer needs makeappx, which is on no PATH and in no Windows SDK\. Install the Windows SDK/, error.message)
    refute_path_exists "#{@folder}.msix"
  end
end
