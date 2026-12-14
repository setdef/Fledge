# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::GlibcRuntime's check of a program a glibc Linux
# runtime's build compiles, from what readelf -d prints of it, which a
# stand-in for the builder answers.
class RuntimeBuilderGlibcRuntimeTest < Minitest::Test
  # Answers readelf -d with the dynamic section it was made with.
  class Readelf
    def initialize(dynamic) = @dynamic = dynamic
    def capture(*) = @dynamic
  end

  # readelf -d's lines for a program that needs +needed+, with an RPATH
  # or a RUNPATH of +path+.
  def dynamic(needed, rpath: nil, runpath: nil)
    lines = needed.map { |name| " 0x0000000000000001 (NEEDED)             Shared library: [#{name}]" }
    lines << " 0x000000000000000f (RPATH)              Library rpath: [#{rpath}]" if rpath
    lines << " 0x000000000000001d (RUNPATH)            Library runpath: [#{runpath}]" if runpath
    "Dynamic section at offset 0x2d80 contains #{lines.size} entries:\n#{lines.join("\n")}\n"
  end

  def check(text, rpath:, libraries: [])
    RuntimeBuilder::GlibcRuntime.new(Readelf.new(text)).check_links("launcher", rpath:, libraries:)
  end

  def test_a_program_that_needs_glibc_and_the_libraries_it_may_from_its_rpath_passes
    assert_nil check(dynamic(%w[libc.so.6 libm.so.6 ld-linux-x86-64.so.2 libcrypt.so.2], rpath: "$ORIGIN/lib"), rpath: "$ORIGIN/lib",
      libraries: [/\Alibcrypt\.so\.\d+\z/])
  end

  def test_a_program_that_needs_another_library_is_refused_naming_it
    error = assert_raises(RuntimeError) { check(dynamic(%w[libc.so.6 libz.so.1], rpath: "$ORIGIN/lib"), rpath: "$ORIGIN/lib") }

    assert_equal "launcher needs libraries a runtime does not ship: libz.so.1", error.message
  end

  # What a build compiles contains the start code of the glibc it is
  # built against, so each runtime builds in the image of its floor.
  def test_each_linux_runtime_builds_in_the_image_of_its_floor_for_its_processor
    Fledge::Platform.names.grep(/-linux\z/).product([false, true]).each do |name, opt_in|
      builder = RuntimeBuilder.new(platform: Fledge::Platform.find(name), opt_in:)

      assert_match(%r{\Aquay\.io/pypa/manylinux_#{builder.linux_floor.glibc.tr('.', '_')}_#{name.delete_suffix('-linux')}:}, builder.glibc_image)
    end
  end

  def test_a_floor_whose_image_sources_yml_lacks_stops_the_build
    builder = RuntimeBuilder.new(platform: Fledge::Platform.find("x86_64-linux"))
    builder.sources.fetch("manylinux").fetch("images").clear
    error = assert_raises(RuntimeError) { builder.glibc_image }

    assert_equal "runtime/sources.yml's manylinux pin has no image of glibc 2.28 for x86_64-linux", error.message
  end

  # LD_LIBRARY_PATH overrides a RUNPATH, so a person's settings could
  # give the program another library than the runtime's.
  def test_a_program_with_a_runpath_or_without_its_rpath_is_refused
    runpath = assert_raises(RuntimeError) { check(dynamic(%w[libc.so.6], runpath: "$ORIGIN/lib"), rpath: "$ORIGIN/lib") }
    other = assert_raises(RuntimeError) { check(dynamic(%w[libc.so.6], rpath: "/build/lib"), rpath: "$ORIGIN/lib") }

    assert_equal "launcher has a RUNPATH, which LD_LIBRARY_PATH overrides", runpath.message
    assert_equal "launcher has no RPATH of $ORIGIN/lib", other.message
  end

  # A launcher that loads libruby by its path needs no RPATH, and one it
  # had would lead the loader to whatever folder it names.
  def test_a_program_that_needs_no_rpath_passes_without_one_and_is_refused_with_one
    assert_nil check(dynamic(%w[libc.so.6 libdl.so.2]), rpath: nil)
    error = assert_raises(RuntimeError) { check(dynamic(%w[libc.so.6], rpath: "$ORIGIN/lib"), rpath: nil) }

    assert_equal "launcher has an RPATH, and needs none", error.message
  end
end
