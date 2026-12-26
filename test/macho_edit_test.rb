# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require "macho"

# How Fledge::MachoEdit changes a Mach-O file and signs it, the same on
# every system. test/macho_edit_codesign_test.rb asks Apple's codesign what it
# thinks of the result.
class MachoEditTest < Minitest::Test
  LIBSYSTEM = "/usr/lib/libSystem.B.dylib"

  def file(cpu: nil)
    Binaries.macho(needed: [LIBSYSTEM], rpaths: %w[@loader_path/a /opt/b], cpu:)
  end

  def absolute
    -> (rpath) { rpath.start_with?("/") }
  end

  def read(bytes)
    Fledge::Binary::Macho.binary(bytes, "x.bundle")
  end

  def signature(bytes)
    part = MachO::MachOFile.new_from_bin(bytes.dup)
    command = part.command(:LC_CODE_SIGNATURE).first
    MachO::CodeSigning::SuperBlob.new(part.serialize.byteslice(command.dataoff, command.datasize))
      .blob(MachO::CodeSigning::CSSLOT_CODEDIRECTORY)
  end

  def delete(bytes, name: "lib/x.bundle")
    Fledge::MachoEdit.delete_run_paths(bytes, name:, &absolute)
  end

  def test_the_run_paths_picked_go_and_the_file_is_signed
    edited, gone = delete(file)

    assert_equal ["/opt/b"], gone
    assert_equal ["@loader_path/a"], read(edited).rpaths
    refute_nil signature(edited)
  end

  def test_the_same_file_gives_the_same_bytes
    assert_equal delete(file).first, delete(file).first
  end

  # An x86_64 file as lld links it has no signature.
  def test_a_file_with_no_signature_is_signed_with_its_name_and_then_keeps_it
    signed, = delete(file(cpu: "x86_64"), name: "lib/first.bundle")
    edited = Fledge::MachoEdit.change_needed(signed, { LIBSYSTEM => "@loader_path/s" }, name: "lib/other.bundle")

    assert_equal "first.bundle", signature(edited).identifier
    assert_equal ["@loader_path/s"], read(edited).needed
  end

  # lld signs an arm64 file as the file it writes.
  def test_a_signed_file_keeps_its_identifier
    edited, = delete(file, name: "lib/other.bundle")

    assert_equal signature(file).identifier, signature(edited).identifier
  end

  def test_a_file_with_nothing_to_change_is_the_file_itself
    bytes = file

    assert_same bytes, Fledge::MachoEdit.delete_run_paths(bytes, name: "x.bundle") { false }.first
    assert_same bytes, Fledge::MachoEdit.change_needed(bytes, { "/nowhere" => "/x" }, name: "x.bundle")
  end

  def test_each_part_of_a_universal_file_is_edited_and_signed
    parts = [file, file(cpu: "x86_64")].map { |bytes| MachO::MachOFile.new_from_bin(bytes.dup) }

    edited, gone = delete(MachO::FatFile.new_from_machos(*parts).serialize)

    assert_equal ["/opt/b"], gone
    identifiers = Fledge::Binary::Macho.files(edited, "x.bundle").map do |part|
      assert_equal ["@loader_path/a"], read(part.serialize).rpaths
      signature(part.serialize).identifier
    end
    assert_equal [signature(file).identifier, "x.bundle"].sort, identifiers.sort
  end

  def test_a_name_that_does_not_fit_says_how_to_make_room
    error = assert_raises(Fledge::Error) do
      Fledge::MachoEdit.change_needed(file, { LIBSYSTEM => "@loader_path/#{'x' * 100_000}" }, name: "lib/x.bundle")
    end

    assert_includes error.message, "-headerpad_max_install_names"
  end

  def test_a_damaged_file_is_refused_by_name
    error = assert_raises(Fledge::Error) { delete(file.byteslice(0, 40)) }

    assert_includes error.message, "lib/x.bundle"
  end

  # The bytes where the arm64 file's signature starts.
  def signature_offset
    MachO::MachOFile.new_from_bin(file.dup).command(:LC_CODE_SIGNATURE).first.dataoff
  end

  # A signature that can't be read gives no identifier to keep.
  def test_a_damaged_signature_is_replaced_by_one_with_the_files_name
    from = signature_offset
    { "no signature magic" => [from, 0], "more blobs than a signature has" => [from + 8, 2 ** 31], "no code directory" => [from + 8, 0] }.each do |what, (at, value)|
      damaged = file.dup.tap { |bytes| bytes[at, 4] = [value].pack("N") }

      edited, = delete(damaged)

      assert_equal "x.bundle", signature(edited).identifier, what
    end
  end

  def test_a_signature_with_more_after_it_than_padding_is_refused
    error = assert_raises(Fledge::Error) { delete(file + ("x" * 100)) }

    assert_equal "lib/x.bundle has a signature that does not end it", error.message
  end

  def test_a_file_that_cannot_be_signed_is_refused_by_name
    bytes = file
    error = assert_raises(Fledge::Error) { delete(bytes.sub("__LINKEDIT", "__LINKEDIX")) }

    assert_includes error.message, "lib/x.bundle could not be edited: "
  end
end
