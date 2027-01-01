# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What Fledge::Binary reads from compiled files: files LLVM's compiler and
# linker made (test/support/binaries.rb), read as any compiler's are.
class BinaryTest < Minitest::Test
  def parse(files)
    Fledge::Binary.parse(files)
  end

  def one(bytes)
    parse({ "file" => bytes })["file"]
  end

  def test_reads_the_libraries_an_elf_file_needs_and_the_oldest_glibc_it_runs_on
    binary = one(Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17]))

    assert_equal [:elf, %w[libc.so.6], "2.34"], [binary.format, binary.needed, binary.glibc_minimum]
    assert_equal %w[libcrypt.so.2 libm.so.6 libc.so.6 ld-linux-x86-64.so.2],
      one(Binaries.elf(needed: %w[libcrypt.so.2 libm.so.6 libc.so.6 ld-linux-x86-64.so.2])).needed
    assert_nil one(Binaries.elf(needed: %w[libc.so.6])).glibc_minimum
  end

  def test_reads_the_dylibs_a_mach_o_file_loads_and_the_oldest_macos_it_runs_on
    binary = one(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]))

    assert_equal [:macho, %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib], "14.0"], [binary.format, binary.needed, binary.macos_minimum]
    assert_equal "27.1", one(Binaries.macho(minos: "27.1")).macos_minimum
  end

  # The name a library gives itself, which a loader matches a later need
  # against once the library is loaded: an ELF file's SONAME, a Mach-O
  # dylib's install name (LC_ID_DYLIB). A file with none, or a bundle,
  # has none.
  def test_reads_the_name_a_library_gives_itself
    assert_equal "libraylib.so.600", one(Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600")).soname
    assert_nil one(Binaries.elf(needed: %w[libc.so.6])).soname
    assert_equal "@rpath/libraylib.600.dylib",
      one(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib")).soname
    assert_nil one(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])).soname
  end

  # A system starts a program in a process of its own, where nothing else
  # is loaded. An ELF program is a position-independent one, whose e_type is
  # a library's, and a library with a SONAME may be one that can also be
  # started, as glibc's libc.so.6 can.
  def test_tells_a_program_from_a_library
    program = -> (bytes) { one(bytes).program }

    assert program.call(Binaries.elf(needed: %w[libraylib.so.600 libc.so.6], program: "/lib64/ld-linux-x86-64.so.2"))
    assert program.call(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libraylib.600.dylib], program: true))
    %w[console windows].each { |kind| assert program.call(Binaries.pe(needed: %w[KERNEL32.dll], program: kind)) }

    refute program.call(Binaries.elf(needed: %w[libc.so.6]))
    refute program.call(Binaries.elf(needed: %w[libc.so.6], soname: "libray.so", program: "/lib64/ld-linux-x86-64.so.2"))
    refute program.call(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))
    refute program.call(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib"))
    refute program.call(Binaries.pe(needed: %w[KERNEL32.dll]))
  end

  # Where Linux's loader looks for the libraries an ELF file needs: the
  # folders its RUNPATH names, in order, as the linker wrote them.
  def test_reads_the_folders_an_elf_files_run_path_names
    assert_equal ["$ORIGIN/../tmp/installdir/lib", "/opt/xml/lib"],
      one(Binaries.elf(needed: %w[libc.so.6 libxml2.so.2], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib")).rpaths
    assert_empty one(Binaries.elf(needed: %w[libc.so.6 libxml2.so.2])).rpaths
  end

  # The processor each file's code is for, by Fledge::Platform#cpu's
  # names, whichever processor the computer reading it has, from the
  # file's header.
  def test_reads_the_processor_an_elf_or_mach_o_files_code_is_for
    found = {
      Binaries.elf(needed: %w[libc.so.6]) => ["x86_64"],
      Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "aarch64") => ["aarch64"],
      Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "i386") => ["i386"],
      Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "arm") => ["arm"],
      Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]) => ["aarch64"],
      Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib /usr/local/opt/libxml2/lib/libxml2.2.dylib], cpu: "x86_64") => ["x86_64"],
    }

    assert_equal found.values, found.keys.map { |bytes| one(bytes).architectures }
  end

  def test_reads_the_processor_a_pe_files_code_is_for
    assert_equal [["x86_64"], ["aarch64"]],
      [Binaries.pe(needed: %w[KERNEL32.dll]), Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll], cpu: "aarch64")].map { |bytes| one(bytes).architectures }
  end

  # A file built for iOS names no macOS to run on.
  def test_a_mach_o_file_for_another_platform_says_no_macos
    assert_nil one(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], platform: "ios")).macos_minimum
  end

  # The import table and the delay import table, and the manifest's dependent assemblies.
  def test_reads_the_dlls_a_pe_file_imports_and_delay_loads
    manifest = '<dependentAssembly><assemblyIdentity type="win32" name="ruby_builtin_dlls" /></dependentAssembly>'
    binary = one(Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll], payload: manifest))

    assert_equal [:pe, %w[KERNEL32.dll libgmp-10.dll], ["ruby_builtin_dlls"]], [binary.format, binary.needed.sort, binary.assemblies]
    assert_equal %w[KERNEL32.dll USER32.dll], one(Binaries.pe(needed: %w[KERNEL32.dll], delayed: %w[USER32.dll])).needed
  end

  def test_reads_whether_a_windows_program_is_a_console_or_a_gui_program
    assert_equal 3, one(Binaries.pe(needed: %w[KERNEL32.dll], program: "console")).subsystem
    assert_equal 2, one(Binaries.pe(needed: %w[KERNEL32.dll], program: "windows")).subsystem
  end

  # A file that begins as compiled code does but holds none, a Java class or a text that starts with MZ,
  # and the files after it are still read. An archive is code that links
  # nothing, which nothing need read.
  def test_only_what_holds_code_is_compiled_code
    found = parse({
      "Main.class" => [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 65].pack("C*"),
      "notes.txt" => "MZ is where the notes begin\n",
      "a.bundle" => Binaries.macho(needed: %w[/usr/lib/libz.1.dylib]),
      "libruby.a" => "!<arch>\nfoo.o/",
      "b.so" => Binaries.elf(needed: %w[libm.so.6]),
      "plain.rb" => "puts 'ELF'\n",
    })

    assert_equal %w[a.bundle b.so libruby.a], found.keys.sort
    assert_equal [:archive, []], [found.fetch("libruby.a").format, found.fetch("libruby.a").needed]
    assert_equal %w[libm.so.6], found.fetch("b.so").needed
  end

  # A class file begins with the bytes of a universal Mach-O file, and
  # tells them apart after those, where a universal file counts its parts
  # and a class file gives its version.
  def test_a_java_class_file_is_not_a_universal_mach_o_file
    class_file = [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52].pack("C*")
    universal = [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2].pack("C*")

    assert_nil Fledge::Binary.format_of(class_file)
    assert_nil Fledge::Binary.format_of([0xCA, 0xFE, 0xBA, 0xBE, 0, 3, 0, 45].pack("C*"))
    assert_equal :macho, Fledge::Binary.format_of(universal)
    assert_equal :macho, Fledge::Binary.format_of([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 44].pack("C*"))
    assert_nil Fledge::Binary.format_of([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 0].pack("C*"))
    assert_nil Fledge::Binary.format_of([0xCA, 0xFE, 0xBA, 0xBE].pack("C*")), "a file this short says nothing of its parts"
  end
end
