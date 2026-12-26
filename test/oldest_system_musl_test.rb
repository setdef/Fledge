# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../lib/fledge/oldest_system"

# Fledge::OldestSystem on musl Linux, whose symbols have no versions: a
# ruby needs a newer musl than apps support when it takes a symbol that
# neither that musl nor the ruby itself defines. musl gained renameat2 in
# 1.2.6, and statx in 1.2.5.
class OldestSystemMuslTest < Minitest::Test
  def problem(files, platform: "x86_64-linux-musl")
    Dir.mktmpdir do |folder|
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.binwrite(File.join(folder, path), bytes)
      end
      Fledge::OldestSystem.of(Fledge::Platform.find(platform), opt_in: false).problem(folder, "a runtime")
    end
  end

  def late = Binaries.elf(imports: %w[renameat2 statx])

  def refusal(path)
    "needs a newer musl than #{Fledge::Platform::MUSL_MINIMUM}, the oldest that apps on a runtime support: #{path} (renameat2)"
  end

  def test_a_ruby_that_takes_only_what_the_oldest_musl_has_passes_on_both_processors
    files = { "lib/libruby.so.4.1.0" => Binaries.elf(imports: %w[statx qsort_r]), "lib/ruby/set.rb" => "class Set; end\n" }

    %w[x86_64-linux-musl aarch64-linux-musl].each { |platform| assert_nil problem(files, platform:), platform }
  end

  def test_a_file_that_takes_what_a_newer_musl_gained_is_named_with_it
    assert_equal refusal("lib/libruby.so.4.1.0"), problem({ "lib/libruby.so.4.1.0" => late })
  end

  def test_what_another_file_of_the_ruby_defines_is_not_the_c_librarys_to_give
    assert_nil problem({ "lib/ext.so" => late, "lib/libruby.so.4.1.0" => Binaries.elf(exports: %w[renameat2]) })
  end

  # The loader starts a program whose weak symbol nothing defines.
  def test_a_weak_symbol_needs_no_musl
    assert_nil problem({ "lib/libruby.so.4.1.0" => Binaries.elf(weak: %w[renameat2]) })
  end

  # A static program takes nothing from a C library. An ELF file with no
  # section headers has no table of dynamic symbols to read either.
  def test_a_file_with_no_dynamic_symbols_shows_nothing
    stripped = late.dup
    stripped[40, 8] = "\0" * 8
    stripped[60, 4] = "\0" * 4

    assert_equal "has no ELF file that could be read, so nothing shows which musl it needs", problem({ "tools/appimage-runtime" => stripped })
  end

  def test_a_ruby_with_no_file_that_could_be_read_fails
    assert_equal "has no ELF file that could be read, so nothing shows which musl it needs", problem({ "bin/ruby" => "#!/bin/sh\n" })
  end

  def test_a_damaged_file_is_named
    error = assert_raises(Fledge::Error) { problem({ "lib/libruby.so.4.1.0" => late.byteslice(0, 100) }) }

    assert_match(/libruby\.so\.4\.1\.0 is a damaged ELF file/, error.message)
  end
end
