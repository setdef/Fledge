# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "support/binaries"

# The Visual C++ runtime an app carries (Fledge::VisualCRuntime): copied
# from a folder that stands for the building computer's System32, which
# holds stand-ins the fixtures build, never Microsoft's own files.
class VisualCRuntimeTest < Minitest::Test
  def setup
    @system32 = Dir.mktmpdir("fledge-system32")
    @msvcp = Binaries.pe(needed: %w[VCRUNTIME140.dll VCRUNTIME140_1.dll KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll])
    @vcruntime = Binaries.pe(needed: %w[KERNEL32.dll])
    File.binwrite(File.join(@system32, "msvcp140.dll"), @msvcp)
    File.binwrite(File.join(@system32, "vcruntime140.dll"), @vcruntime)
  end

  def teardown
    FileUtils.rm_rf(@system32) if @system32
  end

  def runtime(names)
    Fledge::VisualCRuntime.new(names, folder: @system32)
  end

  # A gem's DLL that needs only msvcp140.dll still needs what msvcp140.dll
  # needs of the runtime, so the app carries those too, each by the name
  # the folder gives it, in the folder Ruby's DLLs are searched in.
  def test_carries_each_dll_and_the_runtime_dlls_it_needs
    File.binwrite(File.join(@system32, "vcruntime140_1.dll"), @vcruntime)
    carried = runtime(["MSVCP140.dll"])
    assert_empty carried.problems
    entries = carried.entries("ruby/bin")
    assert_equal %w[msvcp140.dll vcruntime140.dll vcruntime140_1.dll].map { |name| "ruby/bin/#{name}" }, entries.map(&:path)
    assert_equal [@msvcp, @vcruntime, @vcruntime], entries.map(&:content)
  end

  # The app's notice of what it ships says where each DLL came from.
  def test_says_where_each_dll_was_found
    assert_equal({ "msvcp140.dll" => File.join(@system32, "msvcp140.dll") }, runtime(["MSVCP140.dll"]).sources.slice("msvcp140.dll"))
  end

  # A DLL the folder lacks is a problem that says where it was looked
  # for and how it gets there.
  def test_names_a_dll_the_building_computer_lacks
    problems = runtime(["MSVCP140.dll"]).problems
    assert_equal [
      "VCRUNTIME140_1.dll, of Microsoft's Visual C++ runtime, which accept-additional-license-obligations { visual-c-runtime } copies into the app from " \
        "#{@system32}, is not there. Install Microsoft's Visual C++ Redistributable on this computer, which puts it there.",
    ], problems
  end

  # The app that Fledge is in ships DLLs that its project chose to, and a
  # person's computer may lack them, or have others.
  def test_takes_a_dll_from_an_app_that_ships_it_before_the_computer
    Dir.mktmpdir do |held|
      File.binwrite(File.join(held, "MSVCP140.dll"), @vcruntime)
      carried = Fledge::VisualCRuntime.new(["msvcp140.dll", "VCRUNTIME140.dll"], folder: @system32, held:)

      assert_empty carried.problems
      assert_equal({ "MSVCP140.dll" => File.join(held, "MSVCP140.dll"), "vcruntime140.dll" => File.join(@system32, "vcruntime140.dll") }, carried.sources)
      assert_equal [@vcruntime, @vcruntime], carried.entries("ruby/bin").map(&:content)
    end
  end

  def test_a_folder_that_is_not_there_has_no_dll
    lacking = Fledge::VisualCRuntime.new(["vcruntime140.dll"], folder: File.join(@system32, "none"), held: File.join(@system32, "gone"))

    assert_equal 1, lacking.problems.size
    assert_empty lacking.sources
  end

  def test_carries_nothing_when_nothing_needs_it
    assert_empty runtime([]).entries("ruby/bin")
  end
end
