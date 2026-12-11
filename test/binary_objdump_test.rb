# frozen_string_literal: true

require_relative "test_helper"

# What Fledge::Binary::Objdump keeps of the text objdump -p prints for an
# ELF file, which needs no tool to read, so it runs on every system.
class BinaryObjdumpTest < Minitest::Test
  # objdump -p of an extension compiled with GCC 13.3 on glibc 2.39.
  SECTION = <<~TEXT
    Version References:
      required from libstdc++.so.6:
        0x0bafd179 0x00 05 CXXABI_1.3.9
        0x0297f879 0x00 04 GLIBCXX_3.4.29
        0x0297f871 0x00 03 GLIBCXX_3.4.21
      required from libc.so.6:
        0x0d696914 0x00 02 GLIBC_2.4
        0x06969194 0x00 01 GLIBC_2.14
        0x09691a75 0x00 06 GLIBC_2.2.5
  TEXT

  def test_the_newest_version_of_each_family_is_kept_by_number_not_by_text
    assert_equal({ "CXXABI" => "1.3.9", "GLIBCXX" => "3.4.29", "GLIBC" => "2.14" }, Fledge::Binary::Objdump.symbol_versions(SECTION))
  end

  def test_a_family_with_no_dotted_number_is_not_a_version
    section = "Version References:\n  required from libstdc++.so.6:\n    0x1 0x00 02 CXXABI_TM_1\n    0x2 0x00 01 GLIBCXX_3.4\n"

    assert_equal({ "GLIBCXX" => "3.4" }, Fledge::Binary::Objdump.symbol_versions(section))
  end

  def test_a_file_with_no_version_references_has_none
    assert_empty Fledge::Binary::Objdump.symbol_versions("NEEDED libc.so.6\n")
  end

  def test_glibc_minimum_is_the_glibc_family
    binary = Fledge::Binary::Objdump.binary("Dynamic Section:\n  NEEDED libc.so.6\n\n#{SECTION}")

    assert_equal "2.14", binary.glibc_minimum
    assert_nil Fledge::Binary::Objdump.binary("Dynamic Section:\n  NEEDED libm.so.6\n").glibc_minimum
  end
end
