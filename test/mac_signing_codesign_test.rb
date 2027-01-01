# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/recorded_commands"
require "macho"

# What is done about a file whose signature codesign refuses once it has signed
# it, with a codesign that adds a line to each file it signs.
# test/integration/mac_signing_gem_files_test.rb has the real one.
class MacSigningCodesignTest < Minitest::Test
  include RecordedCommands

  PARTS = [nil, "x86_64"].map { |cpu| Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], rpaths: %w[@loader_path/a /opt/b], cpu:) }.freeze

  def setup
    @dir = Dir.mktmpdir
    @refused = []
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(name, bytes)
    File.join(@dir, name).tap { |path| File.binwrite(path, bytes) }
  end

  def universal = MachO::FatFile.new_from_machos(*PARTS.map { |bytes| MachO::MachOFile.new_from_bin(bytes.dup) }).serialize

  def parts(path) = Fledge::Binary::Macho.files(File.binread(path), path).map(&:serialize)

  # Signs +files+, and gives the files of each run that signs, by their names.
  # codesign refuses what the block says it does.
  def sign(*files, &refuses)
    answer = lambda do |*command|
      next command.drop(1).each { |path| File.binwrite(path, "signed\n", mode: "ab") if File.file?(path) } unless command.include?("--verify")

      refused = command.drop(4).find(&refuses)
      raise Fledge::Error, "codesign failed (pid 1 exit 1):\n#{refused}: invalid Info.plist" if refused
    end
    recorded = recording_commands(answer:) { Fledge::MacSigning::Codesign.new(waits: [], teamless: false).sign(["--force"], files) }
    recorded.runs.reject { |command| command.include?("--verify") }.map { |command| command.drop(2) }
  end

  def test_a_universal_file_that_codesign_refuses_is_signed_part_by_part
    watch, other = write("watch", universal), write("other", universal)
    before = parts(watch)

    first, *others = sign(watch, other) { |path| path == watch && parts(path).none? { |part| part.end_with?("signed\n") } }

    assert_equal [watch, other], first
    assert_equal [%w[watch watch]], others.map { |files| files.map { |path| File.basename(path) } }
    assert_equal(before.map { |part| "#{part}signed\n".b }, parts(watch))
    assert_equal "#{universal}signed\n".b, File.binread(other)
  end

  def test_a_file_that_codesign_still_refuses_stops_the_build_by_name
    [universal, PARTS.first].each do |bytes|
      fine, watch = write("fine", bytes), write("watch", bytes)

      error = assert_raises(Fledge::Error) { sign(fine, watch) { |path| path == watch } }

      assert_equal "#{watch} has no valid signature after codesign signed it, so macOS and Apple's notary service could refuse the app. " \
        "If a gem has the file, use another version of the gem, or compile the gem from its source. " \
        "If your project has it, compile it again, or leave it out of the app.\n" \
        "codesign failed (pid 1 exit 1):\n#{watch}: invalid Info.plist", error.message
    end
  end

  # A file that is signed after a bundle's program breaks the bundle's seal, and
  # leaves the program's signature valid.
  def test_a_program_is_judged_without_the_bundle_around_it
    program = write("watch", universal)
    signs = lambda do |*command|
      raise Fledge::Error, "a sealed resource is missing or invalid" if command.include?("--verify") && !command.include?("--ignore-resources")
    end

    recorded = recording_commands(answer: signs) { Fledge::MacSigning::Codesign.new(waits: [], teamless: false).sign(["--force"], [program]) }

    assert_equal 2, recorded.runs.size
  end

  # test/integration/mac_signing_test.rb has the waits with the real codesign.
  def test_codesign_is_run_again_only_while_apples_timestamp_server_does_not_answer
    { Fledge::MacSigning::Codesign::TIMESTAMP_FAILURES.first => 3, "no identity found" => 1 }.each do |failure, runs|
      recorded = recording_commands(answer: -> (*) { raise Fledge::Error, failure }) do
        assert_equal failure, assert_raises(Fledge::Error) { Fledge::MacSigning::Codesign.new(waits: [0, 0], teamless: false).run("a.dmg") }.message
      end

      assert_equal runs, recorded.runs.size, failure
    end
  end

  # A bundle is a folder, which has no parts.
  def test_a_bundle_that_codesign_refuses_stops_the_build
    bundle = File.join(@dir, "A.app")
    FileUtils.mkdir_p(bundle)

    assert_match(/\A#{Regexp.escape(bundle)} has no valid signature/, assert_raises(Fledge::Error) { sign(bundle) { true } }.message)
  end
end
