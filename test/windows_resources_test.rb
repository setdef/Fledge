# frozen_string_literal: true

require_relative "test_helper"

# Fledge::WindowsResources: what it writes into a program, on any
# computer. test/integration/assembly_tools_test.rb has Windows read it.
class WindowsResourcesTest < Minitest::Test
  ICONS = File.expand_path("fixtures/windowed_app/icons", __dir__)

  def identity(**about)
    Fledge::Identity.new(name: "My App", kind: "windowed", identifier: "com.example.MyApp", version: "1.2.3", publisher: "Me",
      copyright: nil, icon: nil, description: nil, long_description: nil, homepage: nil, file_associations: [], **about)
  end

  # The description is the Comments string, which Explorer's Properties
  # dialog shows; an app without one has none.
  def test_the_description_is_the_comments_string
    expected = %w[CompanyName FileDescription InternalName OriginalFilename ProductName].zip(["Me", "My App", "My App", "My App.exe", "My App"]).to_h
    assert_equal expected, Fledge::WindowsResources.strings(identity, "My App.exe")
    assert_equal "Says hello", Fledge::WindowsResources.strings(identity(description: "Says hello"), "My App.exe")["Comments"]
  end

  # The versions as written are strings too, and the launcher's manifest
  # stays. An app without an icon gets none.
  def test_a_program_gets_its_version_information_and_keeps_its_manifest
    leaves = applied(identity(version: "1.2.3.pre.4")).leaves

    strings = %w[CompanyName FileDescription InternalName OriginalFilename ProductName FileVersion ProductVersion]
      .zip(["Me", "My App", "My App", "My App.exe", "My App", "1.2.3.pre.4", "1.2.3.pre.4"]).to_h
    info = Fledge::WindowsResources::VersionInfo.new(numbers: [1, 2, 3, 0], strings:)
    assert_equal({ WindowsProgram::MANIFEST => "<assembly/>".b }.merge(info.resources), leaves)
  end

  def test_a_program_gets_its_icons_images_and_their_group
    icon = Fledge::Icon.new(base: File.join(ICONS, "icon"), name: "icon")

    leaves = applied(identity(icon:)).leaves

    images = Fledge::WindowsResources::Icon.new(File.binread(File.join(ICONS, "icon.ico")), name: "icon.ico").resources(0x409)
    assert_equal images, leaves.select { |(type, _, _), _| [3, 14].include?(type) }
    assert_equal [3, 3, 3, 3, 3, 14, 16, 24], leaves.keys.map(&:first).sort
  end

  def test_a_broken_icon_is_refused_by_its_name_and_the_program_is_left_as_it_was
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "art.ico"), "not an icon")
      program = write(dir)

      error = assert_raises(Fledge::Error) { Fledge::WindowsResources.apply(program, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "art"), name: "art"))) }

      assert_match(/\Aart\.ico isn't a whole \.ico file\./, error.message)
      assert_equal WindowsProgram.bytes, File.binread(program)
    end
  end

  # The numbers are those the version begins with: 3.4 of 3.4rc1, as
  # Windows' Properties dialog has shown it.
  def test_the_numbers_of_a_program_are_the_ones_its_version_begins_with
    { "3.4rc1" => [3, 4, 0, 0], "1.0.3-x" => [1, 0, 3, 0], "5.6.7.8.9" => [5, 6, 7, 8], "2rc" => [2, 0, 0, 0] }.each do |version, expected|
      info = applied(identity(version:)).leaves.fetch([16, 1, 0x409])
      at = info.index([0xFEEF04BD].pack("V"))
      file, product = [8, 16].map { |offset| info.unpack("VV", offset: at + offset).flat_map { |word| [word >> 16, word & 0xFFFF] } }
      assert_equal [expected, expected], [file, product], version
      assert_equal expected, Fledge::WindowsResources.numbers(version), version
    end
  end

  def test_a_version_that_begins_with_no_number_is_refused
    error = assert_raises(Fledge::Error) { applied(identity(version: "x.1")) }

    assert_equal "the version x.1 does not begin with a number", error.message
  end

  # One identity gives one program the same bytes on every computer, so a
  # build on macOS or Linux writes what one on Windows does.
  def test_the_bytes_are_the_same_on_every_computer
    Dir.mktmpdir do |dir|
      program = write(dir)
      icon = Fledge::Icon.new(base: File.join(ICONS, "icon"), name: "icon")

      Fledge::WindowsResources.apply(program, identity: identity(icon:, publisher: "Zoë 株式会社", copyright: "© 2026"))

      assert_equal "92bfa81c545548f5933a6cbd819c5a2bd680bbeab70526a9c2849d242780a4db", Digest::SHA256.file(program).hexdigest
    end
  end

  private def write(dir)
    File.join(dir, "My App.exe").tap { |program| File.binwrite(program, WindowsProgram.bytes) }
  end

  private def applied(identity)
    Dir.mktmpdir do |dir|
      program = write(dir)
      Fledge::WindowsResources.apply(program, identity:)
      Fledge::WindowsResources::Executable.new(File.binread(program), name: "My App.exe").resources
    end
  end
end
