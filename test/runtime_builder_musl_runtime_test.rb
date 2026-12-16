# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::MuslRuntime's check of a program a musl Linux runtime's
# build compiles, from what readelf -d prints of it, and how the builder
# chooses the musl recipe.
class RuntimeBuilderMuslRuntimeTest < Minitest::Test
  # Answers readelf -d with the dynamic section it was made with.
  class Readelf
    def initialize(dynamic) = @dynamic = dynamic
    def capture(*) = @dynamic
  end

  # Records the commands a recipe would run.
  class Commands
    attr_reader :ran

    def initialize = @ran = []
    def run(*command, **) = @ran << command
    def capture(*) = ""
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

  def test_each_musl_platform_builds_with_the_musl_recipe_on_the_platform_it_names
    RuntimeBuilder::MUSL.each do |name, platform|
      assert_same platform, RuntimeBuilder.platform(name)
      assert_predicate platform, :musl?
      assert_same platform, RuntimeBuilder.host_for(platform)
      assert_instance_of RuntimeBuilder::OutfitMusl, RuntimeBuilder.new(platform:, host: platform).__send__(:recipe_class).new(builder: nil, build_dir: nil)
    end
    assert_equal Fledge::Platform.local, RuntimeBuilder.host_for(Fledge::Platform.find("x86_64-linux"))
  end

  def test_each_musl_platform_takes_outfits_musl_ruby
    RuntimeBuilder::MUSL.each_value do |platform|
      [false, true].each do |opt_in|
        url = RuntimeBuilder.new(platform:, host: platform, opt_in:).outfit_pin.fetch("url")

        assert_match(%r{/ruby-[^/]+\.#{platform.cpu.sub('aarch64', 'arm64')}_linux_musl#{'_optin' if opt_in}\.tar\.gz\z}, url)
      end
    end
  end

  # musl has no fortified calls, so a musl program is held to every other
  # protection a glibc one is.
  def test_a_musl_program_is_compiled_and_linked_with_musls_flags_and_held_to_its_protections
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "prefix", "include", "ruby-4.1.0", "x86_64-linux-musl"))
      commands = Commands.new
      recipe = RuntimeBuilder::OutfitMusl.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, File.join(dir, "prefix"))
      recipe.__send__(:link, File.join(dir, "launcher"), [File.join(RuntimeBuilder::Recipe::LAUNCHER, "unix.c")], [], [])
      compile = commands.ran.find { |command| command.include?("-O2") && command.include?("-c") }
      link = commands.ran.find { |command| command.include?("-static-libgcc") }

      assert_equal :musl, recipe.hardening_kind
      RuntimeBuilder::Hardening::COMPILE.fetch(:musl).each { |flag| assert_includes compile, flag }
      refute(compile.any? { |flag| flag.include?("FORTIFY") })
      RuntimeBuilder::Hardening::LINK.fetch(:musl).each { |flag| assert_includes link, flag }
      assert_equal RuntimeBuilder::Hardening::REQUIRED.fetch(:glibc) - ["FORTIFY"], RuntimeBuilder::Hardening::REQUIRED.fetch(:musl)
    end
  end
end
