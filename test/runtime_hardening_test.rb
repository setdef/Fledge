# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# What RuntimeBuilder::Hardening reads of each format's tool output, and
# the flags each recipe passes. test/integration/runtime_hardening_test.rb reads
# files that a real compiler and linker made.
class RuntimeHardeningTest < Minitest::Test
  # What GNU's objdump -p printed of a program built with every
  # protection: Debian's /usr/bin/true, trimmed to the lines read.
  ELF_HARDENED = <<~OUTPUT
    Program Header:
       STACK off    0x0000000000000000 vaddr 0x0000000000000000 paddr 0x0000000000000000 align 2**4
             filesz 0x0000000000000000 memsz 0x0000000000000000 flags rw-
       RELRO off    0x0000000000005c90 vaddr 0x0000000000005c90 paddr 0x0000000000005c90 align 2**0
             filesz 0x0000000000000370 memsz 0x0000000000000370 flags r--

    Dynamic Section:
      NEEDED               libc.so.6
      FLAGS                0x0000000000000008
      FLAGS_1              0x0000000008000001
  OUTPUT

  ELF_IMPORTS = <<~OUTPUT
    DYNAMIC SYMBOL TABLE:
    0000000000000000      DF *UND*	0000000000000000 (GLIBC_2.4)   __stack_chk_fail
    0000000000000000      DF *UND*	0000000000000000 (GLIBC_2.3.4) __memcpy_chk
    0000000000000000      DF *UND*	0000000000000000 (GLIBC_2.2.5) puts
  OUTPUT

  MACHO_HEADER = <<~OUTPUT
    Mach header
          magic cputype cpusubtype  caps    filetype ncmds sizeofcmds      flags
    MH_MAGIC_64   ARM64        ALL  0x00     EXECUTE    17        976   NOUNDEFS DYLDLINK TWOLEVEL PIE
  OUTPUT

  MACHO_SYMBOLS = <<~OUTPUT
    SYMBOL TABLE:
    0000000000000000         *UND* ___stack_chk_fail
    0000000000000000         *UND* ___stack_chk_guard
    0000000000000000         *UND* ___strcpy_chk
    0000000000000000         *UND* _puts
  OUTPUT

  PE_HEADERS = <<~OUTPUT
    DLLCharacteristics [ (0x4160)
      IMAGE_DLL_CHARACTERISTICS_DYNAMIC_BASE (0x40)
      IMAGE_DLL_CHARACTERISTICS_HIGH_ENTROPY_VA (0x20)
      IMAGE_DLL_CHARACTERISTICS_NX_COMPAT (0x100)
    ]
  OUTPUT

  def elf(headers = ELF_HARDENED, imports = ELF_IMPORTS)
    RuntimeBuilder::Hardening.elf(headers, imports)
  end

  def test_a_hardened_elf_program_has_every_protection
    assert_equal ["PIE", "RELRO", "BIND_NOW", "non-executable stack", "stack protector", "FORTIFY"], elf
  end

  def test_an_elf_program_that_is_not_position_independent_lacks_pie
    refute_includes elf(ELF_HARDENED.sub("0x0000000008000001", "0x0000000000000001")), "PIE"
  end

  def test_an_elf_program_with_no_relro_segment_lacks_relro
    refute_includes elf(ELF_HARDENED.sub(/^\s*RELRO off.*\n.*\n/, "")), "RELRO"
  end

  def test_an_elf_program_whose_symbols_bind_lazily_lacks_bind_now
    lazy = ELF_HARDENED.sub("0x0000000000000008", "0x0000000000000000").sub("0x0000000008000001", "0x0000000008000000")

    refute_includes elf(lazy), "BIND_NOW"
  end

  def test_an_elf_program_with_a_bind_now_entry_has_bind_now
    lazy = ELF_HARDENED.sub("0x0000000000000008", "0x0000000000000000").sub("0x0000000008000001", "0x0000000008000000")

    assert_includes elf("#{lazy}  BIND_NOW             0x0000000000000000\n"), "BIND_NOW"
  end

  def test_an_elf_program_with_an_executable_stack_lacks_a_non_executable_one
    refute_includes elf(ELF_HARDENED.sub("flags rw-", "flags rwx")), "non-executable stack"
  end

  def test_an_elf_program_with_no_stack_header_lacks_a_non_executable_stack
    refute_includes elf(ELF_HARDENED.sub(/^\s*STACK off.*\n.*\n/, "")), "non-executable stack"
  end

  def test_an_elf_program_that_imports_no_canary_check_lacks_a_stack_protector
    refute_includes elf(ELF_HARDENED, ELF_IMPORTS.sub("__stack_chk_fail", "abort")), "stack protector"
  end

  def test_an_elf_program_that_imports_no_checked_function_lacks_fortify
    refute_includes elf(ELF_HARDENED, ELF_IMPORTS.sub("__memcpy_chk", "memcpy")), "FORTIFY"
  end

  def test_the_canary_failure_function_alone_is_not_fortify
    only = "DYNAMIC SYMBOL TABLE:\n0000000000000000      DF *UND*\t0000000000000000 (GLIBC_2.4) __stack_chk_fail\n"

    assert_equal ["stack protector"], RuntimeBuilder::Hardening.elf("", only)
  end

  def test_a_hardened_macho_program_has_every_protection
    assert_equal ["PIE", "stack protector", "FORTIFY"], RuntimeBuilder::Hardening.macho(MACHO_HEADER, MACHO_SYMBOLS)
  end

  # Xcode's linker writes MH_HAS_TLV_DESCRIPTORS after PIE in the
  # launcher, which links Ruby's thread-local variables.
  def test_a_macho_programs_pie_flag_is_found_before_the_flags_after_it
    header = MACHO_HEADER.sub("PIE", "WEAK_DEFINES BINDS_TO_WEAK PIE MH_HAS_TLV_DESCRIPTORS")

    assert_includes RuntimeBuilder::Hardening.macho(header, MACHO_SYMBOLS), "PIE"
  end

  def test_a_macho_program_without_the_pie_flag_lacks_pie
    header = MACHO_HEADER.sub(" PIE", "")

    refute_includes RuntimeBuilder::Hardening.macho(header, MACHO_SYMBOLS), "PIE"
  end

  def test_a_macho_program_that_imports_no_canary_check_or_checked_function_has_neither
    assert_equal ["PIE"], RuntimeBuilder::Hardening.macho(MACHO_HEADER, "SYMBOL TABLE:\n0000000000000000         *UND* _puts\n")
  end

  def test_a_hardened_pe_program_has_every_protection
    assert_equal %w[DYNAMIC_BASE HIGH_ENTROPY_VA NX_COMPAT], RuntimeBuilder::Hardening.pe(PE_HEADERS)
  end

  def test_a_pe_program_with_no_dll_characteristics_has_no_protection
    assert_empty RuntimeBuilder::Hardening.pe("DLLCharacteristics [ (0x0)\n]\n")
  end

  # Mach-O has no RELRO: a platform asks only for what it has.
  def test_each_kind_requires_only_what_its_platform_provides
    required = RuntimeBuilder::Hardening::REQUIRED

    assert_includes required.fetch(:glibc), "FORTIFY"
    refute_includes required.fetch(:darwin), "RELRO"
    assert_equal %w[DYNAMIC_BASE HIGH_ENTROPY_VA NX_COMPAT], required.fetch(:windows)
  end

  def test_an_unknown_kind_is_refused
    assert_raises(ArgumentError) { RuntimeBuilder::Hardening.new(kind: :plan9, readers: nil) }
  end

  # Records the commands a recipe would run.
  class Commands
    attr_reader :ran

    def initialize
      @ran = []
    end

    def run(*command, **)
      @ran << command
    end

    def capture(*)
      ""
    end
  end

  # A Mac's launcher is compiled to object files with the flags, and then
  # linked from them.
  def test_a_darwin_compile_makes_object_files_with_the_flags_and_links_them
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "prefix", "include", "ruby-4.0.0", "arm64-darwin"))
      commands = Commands.new
      recipe = RuntimeBuilder::OutfitDarwin.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, File.join(dir, "prefix"))
      recipe.__send__(:link_programs, File.join(dir, "stage"), "libruby.4.1.dylib")
      compile = commands.ran.find { |command| command.include?("-c") && command.include?("-O2") }
      link = commands.ran.find { |command| command.include?("-Wl,-pie") }
      object = File.join(dir, "objects", "launcher", "unix.o")

      RuntimeBuilder::Hardening::COMPILE.fetch(:darwin).each { |flag| assert_includes compile, flag }
      assert_includes link, object
    end
  end

  # Fledge's sources are compiled to object files with the compile
  # flags alone, and then linked from them with the link flags.
  def test_a_glibc_compile_makes_object_files_with_the_flags_and_fortify_and_links_them
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "prefix", "include", "ruby-4.0.0", "x86_64-linux"))
      commands = Commands.new
      recipe = RuntimeBuilder::OutfitLinux.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, File.join(dir, "prefix"))
      sources = %w[unix.c scrub.c].map { |file| File.join(RuntimeBuilder::Recipe::LAUNCHER, file) }
      recipe.__send__(:link, File.join(dir, "launcher"), sources, [], ["-ldl"])
      compile = commands.ran.select { |command| command.include?("-O2") && command.include?("-c") }
      link = commands.ran.find { |command| command.include?("-static-libgcc") }
      object = File.join(dir, "objects", "launcher", "unix.o")

      assert_equal 2, compile.size
      compile.each do |command|
        RuntimeBuilder::Hardening::COMPILE.fetch(:glibc).each { |flag| assert_includes command, flag }
        assert_includes command, "-D_FORTIFY_SOURCE=3"
        refute_includes command, "-pie"
      end
      RuntimeBuilder::Hardening::LINK.fetch(:glibc).each { |flag| assert_includes link, flag }
      assert_includes link, object
      refute(link.any? { |word| word.end_with?(".c") }, "the link takes the objects, not the sources")
    end
  end
end
