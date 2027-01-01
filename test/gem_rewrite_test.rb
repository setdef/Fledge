# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require "fledge/gem_rewrite"
require "openssl"

# A .gem file with other bytes for some of its files, as RubyGems reads it.
class GemRewriteTest < Minitest::Test
  FILES = { "lib/swift.rb" => "# swift\n", "lib/swift.bundle" => "code", "LICENSE.txt" => "MIT\n" }.freeze

  def setup
    @dir = Dir.mktmpdir
    @path = FakeGem.build(@dir, "swift", files: FILES, metadata: { "rubygems_mfa_required" => "true" }).path
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The members of the .gem file, by name.
  def members = tar(File.binread(@path)).to_h { |header, content| [header.full_name, content] }

  # The header and the bytes of each file in the tar +bytes+.
  def tar(bytes) = Gem::Package::TarReader.new(StringIO.new(bytes)).map { |entry| [entry.header, entry.read.to_s] }

  def data = tar(Zlib.gunzip(members.fetch("data.tar.gz")))

  def headers(files) = files.to_h { |header, _| [header.full_name, [header.mode, header.mtime, header.uid, header.uname, header.typeflag]] }

  # Writes the .gem file with +members+ in place of its own.
  def pack(members)
    File.open(@path, "wb") do |io|
      Gem::Package::TarWriter.new(io) { |tar| members.each { |name, bytes| tar.add_file(name, 0o444) { |file| file.write(bytes) } } }
    end
  end

  def test_only_the_bytes_of_the_files_it_is_given_change
    metadata, held = members.fetch("metadata.gz"), data

    Fledge::GemRewrite.new(@path).write({ "lib/swift.bundle" => "signed code" })

    package = Fledge::GemPackage.new(@path)
    assert_equal FILES.merge("lib/swift.bundle" => "signed code"), package.contents
    assert_equal metadata, members.fetch("metadata.gz")
    assert_equal held.map { |header, _| header.full_name }, data.map { |header, _| header.full_name }
    assert_equal headers(held), headers(data)
  end

  def test_gems_checksums_are_those_of_what_it_has
    Fledge::GemRewrite.new(@path).write({ "lib/swift.bundle" => "signed code" })

    sums = YAML.safe_load(Zlib.gunzip(members.fetch("checksums.yaml.gz")))
    assert_equal %w[SHA256 SHA512], sums.keys.sort
    sums.each do |algorithm, files|
      assert_equal members.slice("metadata.gz", "data.tar.gz").transform_values { |bytes| Digest(algorithm).hexdigest(bytes) }, files
    end
  end

  # A gem that an old RubyGems built has checksums of another kind, or none.
  def test_a_gem_keeps_the_kinds_of_checksum_it_has
    old = members.except("checksums.yaml.gz")
    pack(old.merge("checksums.yaml.gz" => Zlib.gzip(YAML.dump("SHA1" => { "data.tar.gz" => Digest::SHA1.hexdigest(old.fetch("data.tar.gz")) }))))
    Fledge::GemRewrite.new(@path).write({ "lib/swift.bundle" => "signed code" })
    assert_equal({ "SHA1" => { "data.tar.gz" => Digest::SHA1.hexdigest(members.fetch("data.tar.gz")) } }, YAML.safe_load(Zlib.gunzip(members.fetch("checksums.yaml.gz"))))

    pack(old)
    Fledge::GemRewrite.new(@path).write({ "lib/swift.bundle" => "signed code" })
    assert_equal %w[data.tar.gz metadata.gz], members.keys.sort
    assert_equal "signed code", Fledge::GemPackage.new(@path).contents.fetch("lib/swift.bundle")
  end

  def test_an_added_file_is_dated_as_the_gems_files_are
    Fledge::GemRewrite.new(@path).write({}, added: { "Swift.app/Contents/_CodeSignature/CodeResources" => "seal", "#{'a' * 60}/#{'b' * 60}" => "" })

    assert_equal "seal", Fledge::GemPackage.new(@path).contents.fetch("Swift.app/Contents/_CodeSignature/CodeResources")
    assert_equal 1, data.map { |header, _| header.mtime }.uniq.size
    error = assert_raises(Fledge::Error) { Fledge::GemRewrite.new(@path).write({}, added: { "a" * 101 => "" }) }
    assert_equal "#{'a' * 101} is too long a path for a .gem file", error.message
  end

  # Another program than gem build can begin each path with "./".
  def test_a_path_that_begins_at_the_folder_is_the_same_path
    io = StringIO.new("".b)
    Gem::Package::TarWriter.new(io) { |tar| tar.add_file("./lib/swift.bundle", 0o644) { |file| file.write("code") } }
    pack(members.except("checksums.yaml.gz").merge("data.tar.gz" => Zlib.gzip(io.string)))

    Fledge::GemRewrite.new(@path).write({ "lib/swift.bundle" => "signed code" })

    assert_equal ["./lib/swift.bundle"], data.map { |header, _| header.full_name }
    assert_equal({ "lib/swift.bundle" => "signed code" }, Fledge::GemPackage.new(@path).contents)
  end

  # The author's certificate is in the metadata, which stays as it was.
  def test_no_signature_of_the_gems_author_is_left
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { assert_no_signature_is_left }
  end

  def assert_no_signature_is_left
    sign_as_its_author
    policy = Gem::Security::Policy.new("signed", verify_data: true, verify_signer: true, only_signed: true, only_trusted: false)
    assert Gem::Package.new(@path, policy).verify
    rewrite = Fledge::GemRewrite.new(@path)
    assert_predicate rewrite, :signed?

    rewrite.write({ "lib/swift.bundle" => "signed code" })

    assert_equal %w[checksums.yaml.gz data.tar.gz metadata.gz], members.keys.sort
    refute_predicate Fledge::GemRewrite.new(@path), :signed?
    assert_raises(Gem::Security::Exception) { Gem::Package.new(@path, policy).verify }
    assert_equal 1, Fledge::GemPackage.new(@path).spec.cert_chain.size
  end

  def sign_as_its_author
    key = Gem::Security.create_key("rsa")
    certificate = Gem::Security.create_cert_self_signed(Gem::Security.create_cert_email("author@example.com", key).subject, key)
    spec = Gem::Package.new(@path).spec
    spec.signing_key = key
    spec.cert_chain = [certificate]
    source = File.join(@dir, "source-swift-1.0.0-ruby")
    Dir.chdir(source) { FileUtils.mv(Gem::Package.build(spec, true), @path) }
  end
end
