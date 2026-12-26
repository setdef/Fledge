# frozen_string_literal: true

require "digest"
require "json"
require_relative "test_helper"
require_relative "support/outfit_pair"

# Fledge::RuntimeJoin joining a kit with a ruby: the one it was built on,
# and others, whose standard library is in a folder of another name, whose
# files have other names, or which lack what a runtime needs.
class RuntimeJoinFittingTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  TESTED = OutfitPair.url("1.0.0")
  OTHER = OutfitPair.url("0.5.3", "ruby-4.1.0-preview7.x86_64_linux.tar.gz")

  # The end of the SPDX identifier that OutfitPair's bill gives libruby.
  FILE = "DocumentRef-outfit-ruby:SPDXRef-File-"

  def setup
    @dir = Dir.mktmpdir
    @pair = OutfitPair.new(@dir)
    @tested = @pair.outfit(TESTED)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def ruby(archive, url = OTHER)
    Fledge::RuntimeJoin::Ruby.new(url:, sha256: Digest::SHA256.file(archive).hexdigest, pinned_by: "the project chooses", advice: "Choose another.")
  end

  def join(kit, archive, **)
    Fledge::RuntimeJoin.new(LINUX).call(kit:, outfit: archive, to: File.join(@dir, "out", "runtime.tar.gz"), **)
  end

  def refused(kit, archive, **)
    assert_raises(Fledge::Error) { join(kit, archive, ruby: ruby(archive), **) }.message
  end

  def read(runtime, path)
    Fledge::Archive.read(runtime, "#{OutfitPair::TOP}/#{path}").force_encoding(Encoding::UTF_8)
  end

  def linked(runtime)
    JSON.parse(read(runtime, Fledge::Sbom::PATH)).fetch("relationships").map { |each| each.fetch("relatedSpdxElement") }.grep(/\ADocumentRef/)
  end

  # A kit whose documents say what the audit wrote of the ruby it was
  # built on is joined with that ruby byte for byte.
  def test_the_ruby_a_kit_was_built_on_leaves_its_files_as_they_are
    bill = @pair.bill(@tested, TESTED).sub("DocumentRef-outfit-ruby:SPDXRef-File-libruby", "#{FILE}libruby.so.4.1.0")
    fit = { "library" => "4.1.0", "loads" => { "SPDXRef-File-libruby.so.4.1.0" => "lib/libruby.so.4.1" } }

    runtime = join(@pair.kit(@tested, bill:, fit:), @tested)

    assert_equal @pair.notices(TESTED), read(runtime, "notices/NOTICES.txt")
    assert_equal bill, read(runtime, Fledge::Sbom::PATH)
    assert_equal "# Fledge's RubyGems defaults\n", read(runtime, "lib/ruby/4.1.0/rubygems/defaults/operating_system.rb")
  end

  def test_another_ruby_gets_the_kits_files_where_it_looks_for_them
    archive = @pair.outfit(OTHER, library: "4.1.0+8")

    runtime = join(@pair.kit(@tested), archive, ruby: ruby(archive))

    names = Fledge::Archive.names(runtime).map { |name| name.delete_suffix("/").delete_prefix("#{OutfitPair::TOP}/") }

    assert_equal %w[
      lib/ruby
      lib/ruby/4.1.0+8
      lib/ruby/4.1.0+8/rubygems
      lib/ruby/4.1.0+8/rubygems.rb
      lib/ruby/4.1.0+8/rubygems/defaults
      lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb
    ], names.grep(%r{\Alib/ruby}).sort
    assert_equal "Fledge's ruby\n", read(runtime, "bin/ruby")
    assert_equal 0o755, Fledge::Archive::Headers.read(runtime).find { |entry| entry.path.end_with?("bin/ruby") }.mode
  end

  def test_the_notices_give_the_address_of_the_ruby_that_the_runtime_holds
    archive = @pair.outfit(OTHER, library: "4.1.0+8")

    text = read(join(@pair.kit(@tested), archive, ruby: ruby(archive)), "notices/NOTICES.txt")

    assert_includes text, "https://github.com/outfit-rb/builds/releases/download/v0.5.3/ruby-4.1.0-preview7.x86_64_linux.notices.txt\n"
    assert_includes text, "https://github.com/outfit-rb/builds/releases/download/v0.5.3/ruby-4.1.0-preview7.x86_64_linux.spdx.json\n"
    assert_includes text, "Ships as: lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb"
    refute_includes text, "v1.0.0"
  end

  # A patch release of Ruby names libruby for itself, and the link that the
  # kit's programs load leads to it.
  def test_the_bill_of_materials_refers_to_the_bill_of_the_ruby_that_the_runtime_holds
    archive = @pair.outfit(OTHER, library: "4.1.0+8", libruby: "libruby.so.4.1.1")

    runtime = join(@pair.kit(@tested), archive, ruby: ruby(archive))
    bill = JSON.parse(read(runtime, Fledge::Sbom::PATH))

    assert_equal "#{OTHER}/bill", bill.dig("externalDocumentRefs", 0, "spdxDocument")
    assert_equal Digest::SHA1.hexdigest(read(runtime, Fledge::Sbom::REFERRED)), bill.dig("externalDocumentRefs", 0, "checksum", "checksumValue")
    assert_equal "https://github.com/setdef/Fledge/spdx/#{OutfitPair::TOP}-c0ffee-#{Digest::SHA256.file(archive).hexdigest[0, 16]}", bill.fetch("documentNamespace")
    assert_equal "./lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb", bill.dig("files", 0, "fileName")
    assert_equal ["DocumentRef-outfit-ruby:SPDXRef-Ruby-v0.5.3", "#{FILE}libruby.so.4.1.1"], linked(runtime)
  end

  def test_another_archive_than_the_one_chosen_is_refused
    archive = @pair.outfit(OTHER)

    error = assert_raises(Fledge::Error) { join(@pair.kit(@tested), @tested, ruby: ruby(archive)) }

    assert_equal "#{@tested} has SHA-256 #{Digest::SHA256.file(@tested).hexdigest}, but the project chooses #{OTHER}, " \
      "whose SHA-256 is #{Digest::SHA256.file(archive).hexdigest}.", error.message
  end

  def test_a_ruby_without_a_library_that_fledges_programs_load_is_refused
    archive = @pair.outfit(OTHER, more: { "lib/libruby.so.4.1" => nil, "lib/libruby.so.4.2" => { link: "libruby.so.4.1.0" } })

    assert_equal "ruby-4.1.0-preview7.x86_64_linux.tar.gz, from Outfit's release v0.5.3, can't be used: it has no lib/libruby.so.4.1, which Fledge's programs load. " \
      "Choose another.", refused(@pair.kit(@tested), archive)
  end

  def test_a_library_that_links_to_itself_is_refused
    archive = @pair.outfit(OTHER, more: { "lib/libruby.so.4.1" => { link: "libruby.so.4.1" } })

    assert_includes refused(@pair.kit(@tested), archive), "its lib/libruby.so.4.1 is a link that leads to itself"
  end

  def test_an_archive_that_holds_no_one_standard_library_is_refused
    none = @pair.outfit(OTHER, more: { "lib/ruby/4.1.0/rubygems.rb" => nil })

    assert_includes refused(@pair.kit(@tested), none), "it holds no one Ruby library ()"
    two = @pair.outfit(OTHER, more: { "lib/ruby/4.2.0/rubygems.rb" => "module Gem; end\n" })

    assert_includes refused(@pair.kit(@tested), two), "it holds no one Ruby library (4.1.0, 4.2.0)"
  end

  # Fledge's notices say where the source of glibc is, and Outfit's where
  # that of a library is, each by its path from the folder it is in.
  def test_a_ruby_without_the_source_that_the_notices_give_is_refused
    notices = "#{@pair.notices(TESTED)}glibc's source is in notices/outfit/sources/glibc/.\n"
    kit = @pair.kit(@tested, notices:)
    archive = @pair.outfit(OTHER, notices: "GMP's source is in notices/sources/gmp/, and at https://example.invalid/notices/sources/other/.\n",
      more: { "notices/sources/README" => "none\n" })

    assert_includes refused(kit, archive), "it lacks notices/outfit/sources/glibc/ and notices/outfit/sources/gmp/, the source that an app's notices say it comes with"
    whole = @pair.outfit(OTHER, notices: "GMP's source is in notices/sources/gmp/.\n",
      more: { "notices/sources/glibc/BUILD.txt" => "how\n", "notices/sources/gmp/BUILD.txt" => "how\n" })

    assert_path_exists join(kit, whole, ruby: ruby(whole))
  end

  def test_a_ruby_without_a_bill_that_fledge_can_read_is_refused
    {
nil => "it has no notices/sbom.spdx.json",
"{" => "its notices/sbom.spdx.json, or that of Fledge's kit, is not a bill that Fledge can read",
"{}" => "its notices/sbom.spdx.json, or that of Fledge's kit, is not a bill that Fledge can read",
}.each do |text, said|
      archive = @pair.outfit(OTHER, more: { "notices/sbom.spdx.json" => text })

      assert_includes refused(@pair.kit(@tested), archive), said
    end
  end

  # What the audit writes and what is rewritten here are two pieces of
  # code: a kit that no longer says what is looked for is a fault of
  # Fledge's, and never a runtime whose documents tell of another ruby.
  def test_a_kit_that_does_not_say_what_is_to_be_rewritten_is_refused_naming_the_file
    bill = JSON.parse(@pair.bill(@tested, TESTED))
    {
      { notices: "Nothing of Outfit's, but lib/ruby/4.1.0/\n" } => "notices/NOTICES.txt of Fledge's kit doesn't say #{TESTED.delete_suffix('.tar.gz')}.",
      { notices: "#{TESTED.delete_suffix('tar.gz')}notices.txt\n" } => "notices/NOTICES.txt of Fledge's kit doesn't say lib/ruby/4.1.0/",
      { notices: nil } => "Fledge's kit has no notices/NOTICES.txt",
      { bill: "{}" } => "notices/sbom.spdx.json of Fledge's kit doesn't say lib/ruby/4.1.0/",
      { bill: JSON.generate(bill.merge("documentNamespace" => "https://example.invalid/bill")) } => "notices/sbom.spdx.json of Fledge's kit has no namespace that ends in",
      { bill: JSON.generate(bill.merge("externalDocumentRefs" => [])) } => "notices/sbom.spdx.json of Fledge's kit doesn't refer to Outfit's",
      { fit: { "library" => "4.1.0", "loads" => {} } } => "fledge-kit.json of Fledge's kit gives no path for SPDXRef-File-libruby",
    }.each do |documents, said|
      error = assert_raises(Fledge::Error) { join(@pair.kit(@tested, **documents), @tested) }

      assert_includes error.message, "can't be used: #{said}"
      assert_includes error.message, "This is a fault in Fledge: report it"
    end
  end

  def test_a_kit_that_does_not_say_what_fits_it_is_joined_with_its_ruby_alone
    kit = @pair.kit(@tested, fit: nil)

    assert_equal @pair.notices(TESTED), read(join(kit, @tested), "notices/NOTICES.txt")
    archive = @pair.outfit(OTHER)

    assert_includes refused(kit, archive), "#{kit}, whose fledge-kit.json doesn't say what would fit it to another ruby than #{TESTED}"
  end
end
