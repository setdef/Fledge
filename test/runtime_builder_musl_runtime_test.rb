# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::MuslRuntime's check of a program a musl Linux runtime's
# build compiles, from what readelf -d prints of it.
class RuntimeBuilderMuslRuntimeTest < Minitest::Test
  # Answers readelf -d with the dynamic section it was made with.
  class Readelf
    def initialize(dynamic) = @dynamic = dynamic
    def capture(*) = @dynamic
  end

  def dynamic(needed, rpath: nil)
    lines = needed.map { |name| " 0x0000000000000001 (NEEDED)             Shared library: [#{name}]" }
    lines << " 0x000000000000000f (RPATH)              Library rpath: [#{rpath}]" if rpath
    "Dynamic section at offset 0x2d80 contains #{lines.size} entries:\n#{lines.join("\n")}\n"
  end

  def check(text, rpath:, libraries: [])
    RuntimeBuilder::MuslRuntime.new(Readelf.new(text)).check_links("bin/ruby", rpath:, libraries:)
  end

  def test_a_program_that_needs_musls_c_library_and_libruby_from_its_rpath_passes
    assert_nil check(dynamic(%w[libruby.so.4.1 libc.musl-x86_64.so.1], rpath: "$ORIGIN/../lib"), rpath: "$ORIGIN/../lib",
      libraries: ["libruby.so.4.1"])
    assert_nil check(dynamic(%w[libc.musl-aarch64.so.1]), rpath: nil)
  end

  # A program built against glibc would not load on musl Linux, which
  # has none of glibc's libraries.
  def test_a_program_that_needs_glibc_is_refused_naming_the_library
    error = assert_raises(RuntimeError) { check(dynamic(%w[libc.musl-x86_64.so.1 libc.so.6]), rpath: nil) }

    assert_equal "bin/ruby needs libraries a runtime does not ship: libc.so.6", error.message
  end

  # A runtime's build, of the default runtime of x86_64 musl Linux.
  Builder = Data.define(:platform) do
    def opt_in? = false
    def top = "fledge-runtime-x86_64-linux-musl"
  end

  def finish(libruby)
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "lib"))
      File.binwrite(File.join(stage, "lib", "libruby.so.4.1.0"), libruby)
      RuntimeBuilder::MuslRuntime.new(Builder.new(Fledge::Platform.find("x86_64-linux-musl"))).finish(stage)
    end
  end

  def test_a_runtime_that_runs_on_the_oldest_musl_is_built
    assert_nil finish(Binaries.elf(imports: %w[statx qsort_r]))
  end

  def test_a_runtime_that_needs_a_newer_musl_is_refused_naming_the_file_and_what_it_takes
    error = assert_raises(RuntimeError) { finish(Binaries.elf(imports: %w[renameat2 statx])) }

    assert_equal "fledge-runtime-x86_64-linux-musl needs a newer musl than #{Fledge::Platform::MUSL_MINIMUM}, " \
      "the oldest that apps on fledge-runtime-x86_64-linux-musl support: lib/libruby.so.4.1.0 (renameat2)", error.message
  end

  # Both musl Linux platforms Fledge has runtimes for.
  def musl_platforms
    Fledge::Platform.names.map { |name| RuntimeBuilder.platform(name) }.select(&:musl?)
  end

  def test_each_musl_platform_takes_outfits_musl_ruby
    musl_platforms.each do |platform|
      [false, true].each do |opt_in|
        url = RuntimeBuilder.new(platform:, host: platform, opt_in:).outfit_pin.fetch("url")

        assert_match(%r{/ruby-[^/]+\.#{platform.cpu.sub('aarch64', 'arm64')}_linux_musl#{'_optin' if opt_in}\.tar\.gz\z}, url)
      end
    end
  end
end
