# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"
require "fledge/native_build/runtime_ruby"

# What a build says to somebody whose Windows computer lacks MSYS2, or a
# package of it, with a stand-in for MSYS2's pacman.
class NativeBuildMsys2ToolchainTest < Minitest::Test
  POSTGRESQL = { "msys2_mingw_dependencies" => "postgresql" }.freeze

  def setup
    @msys2 = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@msys2)
  end

  def toolchain(msys2, platform: "x64-mingw-ucrt", taking: :compiling)
    Fledge::NativeBuild::Msys2Toolchain.new(Fledge::NativeBuild::Msys2Packages.public_send(taking, Fledge::Platform.find(platform)), find: -> { msys2 })
  end

  # A gem's package, before it is compiled.
  Package = Data.define(:spec)

  # What the refusal of +gems+, the metadata of each by its name, says on a
  # computer with no MSYS2.
  def refusal(gems, **)
    packages = gems.to_h do |name, metadata|
      gem = Fledge::LockedGem.new(name:, version: "1.0.0", platform: "ruby", remote: "https://rubygems.org/", sha256: nil, credentials: nil)
      [gem, Package.new(Gem::Specification.new(name, "1.0.0") { |spec| spec.metadata = metadata })]
    end
    error = assert_raises(Fledge::GemError) { toolchain(nil, **).check(packages) }
    assert_equal gems.keys, error.gems
    error.message
  end

  # A pacman that has +installed+, and answers what it is asked for and lacks.
  def pacman(*installed)
    StandInProgram.write(File.join(@msys2, "usr", "bin", "pacman.exe"), <<~RUBY)
      abort "not asked what is missing" unless ARGV.shift == "-T"
      lacking = ARGV - #{installed.inspect}
      puts lacking
      exit(lacking.empty? ? 0 : 127)
    RUBY
  end

  def advice(metadata, missing: {}, **) = toolchain(@msys2, **).advice(missing, metadata)

  def root = @msys2.tr("/", "\\")

  def test_a_computer_with_no_msys2_is_told_how_to_get_it_and_what_each_gem_asks_for
    assert_equal <<~TEXT.chomp, refusal({ "fast_blank" => {}, "pg" => POSTGRESQL })
      This computer has no MSYS2, which Fledge compiles gems with on Windows. These gems of the app have to be compiled:
        fast_blank 1.0.0
        pg 1.0.0 (its gemspec asks for MSYS2's mingw-w64-ucrt-x86_64-postgresql)
      Install MSYS2 from https://msys2.org/, or with ridk install if your Ruby is RubyInstaller's. Then run this in MSYS2's shell, and build again:
        pacman -S --needed make mingw-w64-ucrt-x86_64-toolchain mingw-w64-ucrt-x86_64-postgresql
    TEXT
  end

  def test_an_arm64_computer_has_packages_of_its_own
    assert_includes refusal({ "pg" => POSTGRESQL }, platform: "aarch64-mingw-ucrt"),
      "pacman -S --needed make mingw-w64-clang-aarch64-toolchain mingw-w64-clang-aarch64-postgresql"
  end

  # A build for another platform has its own compiler, and takes no library of
  # the computer's.
  def test_a_build_for_another_platform_needs_make_alone
    message = refusal({ "pg" => POSTGRESQL }, taking: :cross_compiling)

    assert_includes message, "\n  pg 1.0.0\n"
    assert message.end_with?("\n  pacman -S --needed make")
    pacman
    assert_nil advice(POSTGRESQL, taking: :cross_compiling)
  end

  def test_a_package_that_two_gems_ask_for_is_installed_once
    message = refusal({ "a" => POSTGRESQL, "b" => POSTGRESQL })

    assert message.end_with?("-toolchain mingw-w64-ucrt-x86_64-postgresql")
  end

  def test_only_the_packages_that_msys2_lacks_are_told_of
    pacman("mingw-w64-ucrt-x86_64-postgresql")

    assert_nil advice(POSTGRESQL)
    assert_equal <<~TEXT.chomp, advice({ "msys2_dependencies" => "bison", "msys2_mingw_dependencies" => "postgresql  glib2" })
      The gem's gemspec asks for MSYS2's bison and mingw-w64-ucrt-x86_64-glib2, which aren't installed.
      Run this in the shell of the MSYS2 in #{root}, then build again:
        pacman -S --needed bison mingw-w64-ucrt-x86_64-glib2
    TEXT
  end

  def test_a_computer_with_an_msys2_compiles
    assert_nil toolchain(@msys2).check({})
  end

  # It has MSYS2, so it isn't told to install that.
  def test_a_computer_whose_msys2_has_no_compiler_is_told_which_packages_have_one
    pacman

    assert_equal <<~TEXT.chomp, advice(POSTGRESQL, missing: { "compiler" => "gcc", "make" => "make" })
      This computer has no C compiler (gcc) and no make, which compiling a gem's extension needs.
      The gem's gemspec asks for MSYS2's mingw-w64-ucrt-x86_64-postgresql, which isn't installed.
      Run this in the shell of the MSYS2 in #{root}, then build again:
        pacman -S --needed mingw-w64-ucrt-x86_64-toolchain make mingw-w64-ucrt-x86_64-postgresql
    TEXT
  end

  # A build for another platform takes make alone from MSYS2.
  def test_an_msys2_with_no_make_is_told_of_the_package_of_make
    assert_equal <<~TEXT.chomp, advice(POSTGRESQL, missing: { "make" => "make" }, taking: :cross_compiling)
      This computer has no make, which compiling a gem's extension needs.
      Run this in the shell of the MSYS2 in #{root}, then build again:
        pacman -S --needed make
    TEXT
  end

  def test_nothing_is_said_of_packages_when_nothing_says_which_are_missing
    assert_nil advice({})
    assert_nil advice(POSTGRESQL), "an MSYS2 with no pacman"
  end

  # A gemspec can ask for a version of a package, as RubyInstaller's guide
  # shows, and pacman takes that as it stands. The shell of MSYS2 would read
  # its < or > as a redirection, so the command quotes it.
  def test_a_version_of_a_package_is_named_and_quoted_for_the_shell
    usb = "mingw-w64-ucrt-x86_64-libusb>=1.0.21"
    metadata = { "msys2_dependencies" => "bison<=3.8.2 flex=2.6.4-4 gawk>1:5 sed<5~rc.1", "msys2_mingw_dependencies" => "libusb>=1.0.21" }
    quoted = "'bison<=3.8.2' flex=2.6.4-4 'gawk>1:5' 'sed<5~rc.1' '#{usb}'"

    assert refusal({ "odd" => metadata }).end_with?("-toolchain #{quoted}")
    pacman
    assert_includes advice(metadata), "bison<=3.8.2 and flex=2.6.4-4 and"
    assert advice({ "msys2_mingw_dependencies" => "libusb>=1.0.21" }).end_with?("\n  pacman -S --needed '#{usb}'")
  end

  # Somebody runs the command, so a gem's author can't put another in it.
  def test_what_is_no_name_of_a_package_stays_out_of_the_command
    message = refusal({ "odd" => { "msys2_dependencies" => "bison;calc $(calc) --config=x a>=$(calc) b>=1'calc >calc c>= d>>e" } })

    assert message.end_with?("-toolchain")
    refute_includes message, "calc"
  end
end
