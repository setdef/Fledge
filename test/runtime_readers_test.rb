# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# Which tools a runtime's build reads its programs' protections with
# (RuntimeBuilder::Readers).
class RuntimeReadersTest < Minitest::Test
  Readers = RuntimeBuilder::Readers

  def test_each_computer_has_tools_for_its_own_formats_and_llvm_for_all
    assert_equal %i[elf], Readers.local("linux").commands.keys
    assert_equal %i[elf macho], Readers.local("darwin").commands.keys
    assert_empty Readers.local("windows").commands
    assert_equal({ elf: "bin/llvm-objdump", macho: "bin/llvm-objdump", pe: "bin/llvm-readobj" }, Readers.llvm("bin").commands)
  end

  def test_the_llvm_that_fledge_llvm_names_comes_before_this_computers_tools
    assert_equal Readers.llvm("bin"), Readers.default("FLEDGE_LLVM" => "bin")
    assert_equal Readers.default({}), Readers.default("FLEDGE_LLVM" => "")
  end
end
