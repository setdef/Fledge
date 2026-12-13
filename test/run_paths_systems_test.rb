# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# That Fledge::RunPaths touches only the files an app's system loads, as
# Fledge::Linkage judges only those: a gem for another system's file ships
# byte for byte, and no tool needs to read it. Every test here gives the
# cleaner readers that read nothing, so that it fails on any computer,
# whatever tools it has, when a file of another format is read or edited.
class RunPathsSystemsTest < Minitest::Test
  NO_READERS = Fledge::Binary::Readers.new(commands: {}, install: "No tool reads anything here.")

  def cleaner(os)
    Fledge::RunPaths.new(readers: NO_READERS, os:)
  end

  def entries(files)
    files.map { |path, content| Fledge::Entry.file(path, content) }
  end

  def test_a_linux_app_ships_a_mach_o_and_a_pe_file_as_they_came
    given = entries("lib/mach.bundle" => Binaries.macho, "lib/windows.dll" => Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll]))

    assert_equal given, cleaner("linux").relative(given)
  end

  def test_a_mac_app_ships_an_elf_file_as_it_came_whatever_run_paths_it_lists
    given = entries("lib/linux.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib"))

    assert_equal given, cleaner("darwin").relative(given)
  end

  def test_a_windows_app_ships_an_elf_and_a_mach_o_file_as_they_came
    given = entries("lib/linux.so" => Binaries.elf(needed: ["libc.so.6"], rpath: "/opt/xml/lib:$ORIGIN/../lib"), "lib/mach.bundle" => Binaries.macho)

    assert_equal given, cleaner("windows").relative(given)
    assert_equal given, cleaner("windows-arm64").relative(given)
  end

  # A class file begins with the four bytes that begin a universal Mach-O
  # file, but is no Mach-O file, and a Mac app ships it as it came.
  def test_a_mac_app_ships_a_java_class_file_as_it_came
    given = entries("test/Foo.class" => "#{[0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 65].pack('C*')}class file bytes")

    assert_equal given, cleaner("darwin").relative(given)
  end

  def test_nothing_is_taken_out_of_a_file_of_another_system
    content = Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib")
    tool = cleaner("darwin")
    tool.clean("lib/linux.so" => content)

    assert_empty tool.removed(content)
  end
end
