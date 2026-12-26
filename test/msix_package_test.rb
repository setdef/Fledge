# frozen_string_literal: true

require_relative "test_helper"
require "rexml/document"
require "zip"
require "zlib"

# Fledge::Msix::Package: the MSIX package Fledge writes itself, read back
# with rubyzip and by the rules of its block map.
class MsixPackageTest < Minitest::Test
  # Files of no, one, and several blocks, and names a part's name can't
  # spell as they are.
  FILES = {
    "AppxManifest.xml" => "<Package/>",
    "app/two blocks.rb" => Random.new(1).bytes(70_000),
    "app/empty" => "",
    "app/Prüfung [1].TXT" => "a" * 65_536,
    "Assets/StoreLogo.png" => "png",
  }.freeze

  def setup
    @dir = Dir.mktmpdir("msix-package")
    @sources = FILES.to_h do |name, content|
      source = File.join(@dir, "in", name)
      FileUtils.mkdir_p(File.dirname(source))
      File.binwrite(source, content)
      [name, source]
    end
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def package(to = "app.msix", files: @sources, **)
    File.join(@dir, to).tap { |path| Fledge::Msix::Package.new(**).pack(files, to: path) }
  end

  def read(path, name)
    Zip::File.open(path) { |zip| zip.glob(name.gsub(/[\[\]{}*?\\]/) { |character| "\\#{character}" }).fetch(0).get_input_stream.read.b }
  end

  def names(path) = Zip::File.open(path) { |zip| zip.entries.map(&:name) }

  def elements(xml, name) = REXML::XPath.match(REXML::Document.new(xml.dup.force_encoding(Encoding::UTF_8)), "//*[local-name()='#{name}']")

  def test_each_file_is_a_part_with_its_own_bytes_and_the_manifest_comes_after_them
    path = package

    assert_equal ["Assets/StoreLogo.png", "app/Pr%C3%BCfung%20%5B1%5D.TXT", "app/empty", "app/two%20blocks.rb", "AppxManifest.xml", "AppxBlockMap.xml", "[Content_Types].xml"],
      names(path)
    FILES.each { |name, content| assert_equal content.b, read(path, Fledge::Msix::Package.part_name(name)), name }
  end

  # Windows expands one block at a time: each begins at a full flush, its
  # size counts its compressed bytes, and its hash is of the bytes they
  # expand to. The entry's local header is what the block map says it is.
  def test_the_block_map_gives_each_block_its_hash_and_compressed_size
    path = package
    bytes = File.binread(path)
    listed = elements(read(path, "AppxBlockMap.xml"), "File")

    assert_equal(FILES.keys.map { |name| name.tr("/", "\\") }.sort, listed.map { |file| file.attributes["Name"] }.sort)
    Zip::File.open(path) do |zip|
      listed.each do |file|
        name = file.attributes["Name"].tr("\\", "/")
        entry = zip.entries.find { |each| each.name.b == Fledge::Msix::Package.part_name(name).b }
        header = file.attributes["LfhSize"].to_i
        assert_equal "PK\u0003\u0004".b, bytes.byteslice(entry.local_header_offset, 4)
        data = bytes.byteslice(entry.local_header_offset + header, entry.compressed_size)
        blocks = file.elements.to_a
        content = FILES.fetch(name).b
        assert_equal content.bytesize, file.attributes["Size"].to_i
        chunks = blocks.map do |block|
          size = block.attributes["Size"].to_i
          chunk = Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(data.byteslice(0, size))
          data = data.byteslice(size..)
          assert_equal [Digest::SHA256.digest(chunk)].pack("m0"), block.attributes["Hash"], name
          chunk
        end
        assert_equal content, chunks.join, name
        assert_equal content.empty? ? "".b : "\x03\x00".b, data, "what follows the blocks of #{name} ends the stream"
      end
    end
  end

  def test_every_part_has_a_content_type
    types = read(package, "[Content_Types].xml")
    defaults = elements(types, "Default").to_h { |element| [element.attributes["Extension"], element.attributes["ContentType"]] }
    overrides = elements(types, "Override").to_h { |element| [element.attributes["PartName"], element.attributes["ContentType"]] }

    assert_equal({ "png" => "image/png", "txt" => "application/octet-stream", "rb" => "application/octet-stream" }, defaults)
    assert_equal ["application/octet-stream", "application/vnd.ms-appx.manifest+xml", "application/vnd.ms-appx.blockmap+xml"],
      overrides.values_at("/app/empty", "/AppxManifest.xml", "/AppxBlockMap.xml")
    assert_equal 3, overrides.size
  end

  # The same files make the same bytes, whenever they were written.
  def test_the_same_files_make_the_same_package
    first = File.binread(package)
    @sources.each_value { |source| File.utime(Time.now + 60, Time.now + 60, source) }

    assert_equal first, File.binread(package("again.msix"))
    refute_equal first, File.binread(package("later.msix", time: 1_700_000_000))
  end

  def test_two_files_that_differ_only_in_case_are_refused
    error = assert_raises(Fledge::Error) { package(files: @sources.merge("app/EMPTY" => @sources.fetch("app/empty"))) }

    assert_equal "app/empty and app/EMPTY differ only in case, and Windows keeps one of them. Rename one.", error.message
  end
end
