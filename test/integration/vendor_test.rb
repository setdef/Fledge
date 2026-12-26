# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/gems"
require_relative "../support/ios"
require_relative "../support/loopback_server"
require_relative "../support/phone_builds"
require "stringio"

# fledge vendor and fledge ios vendor on a Mac, with the real runtimes and
# Xcode's compilers: what they keep, compiled once, gives the app that a
# Mac's own compile gives, on a computer that compiles nothing (a build told
# that it runs on Linux). The tests skip, and fail where FLEDGE_REQUIRE_IOS
# is set, as test/integration/mobile_extensions_project_test.rb's do.
class VendorTest < Minitest::Test
  include IOSRequired
  include PhoneBuilds

  # A gem whose compiled file would hold the path of its source, and whose
  # build writes data beside its extension.
  GREET = {
    "ext/greet/extconf.rb" => "require \"mkmf\"\nFile.write(File.join(__dir__, \"../../built.txt\"), Dir.pwd)\ncreate_makefile(\"greet/greet\")\n",
    "ext/greet/greet.c" => <<~C,
      #include <ruby.h>

      static VALUE where(VALUE self) { return rb_str_new_cstr(__FILE__); }

      void Init_greet(void) { rb_define_singleton_method(rb_define_module("Greet"), "where", where, 0); }
    C
    "lib/greet.rb" => "require \"greet/greet\"\n",
  }.freeze

  def setup
    super
    @runtimes = real_runtimes("ios")
    @server = LoopbackServer.new(@routes = {})
  end

  def teardown
    @server&.stop
    super
  end

  # A project whose app needs the gem greet, from a gem server.
  def project
    greet = FakeGem.build(@dir, "greet", "1.0.0", files: GREET, extensions: ["ext/greet/extconf.rb"])
    @routes["/gems/#{greet.file_name}"] = [200, {}, File.binread(greet.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greet" => ">= 0" }, locked: [greet], remote: @server.url("/"),
      platforms: %w[ruby arm64-darwin])
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\nidentifier \"com.example.MyApp\"\n")
    File.write(File.join(root, "exe/my_app"), "require \"greet\"\nputs Greet.where\n")
    root
  end

  def run_command(command, options, host: Gem::Platform.local, **)
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"))
    status = Dir.chdir(@dir) { command.new(out:, err:, env:, host:, **).perform(options) }
    assert_equal 0, status, err.string
    [out.string, err.string]
  end

  def vendor(root, **) = run_command(Fledge::CLI::Vendor, Fledge::CLI::Vendor::Options.new(path: root, prune: false), **)

  def build(root, out, **) = run_command(Fledge::CLI::Build, Fledge::CLI::Build::Options.new(out:, path: root, target: "arm64-darwin"), **)

  def linux = Gem::Platform.new("x86_64-linux")

  # Every file under +folder+ by its path: a Mach-O file by its size alone,
  # since the linker gives each link a UUID that two folders of different
  # names change, and any other by its bytes.
  def files(folder)
    paths = Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| File.file?(File.join(folder, path)) }
    paths.to_h { |path| [path, File.binread(File.join(folder, path))] }.transform_values { |bytes| macho?(bytes) ? :macho : bytes }
  end

  def macho?(bytes) = Fledge::Binary.format_of(bytes.byteslice(0, 8).to_s) == :macho

  # No file tells of this Mac: its home folder, its temporary folder, or the
  # project's.
  def assert_tells_nothing(file)
    held = Zlib.gunzip(File.binread(file))
    [Dir.home, File.realpath(Dir.tmpdir), @dir, File.realpath(@dir)].uniq.each { |folder| refute_includes held, folder, file }
  end

  def test_a_mac_app_built_elsewhere_from_what_a_mac_compiled_is_the_one_a_mac_builds
    root = project
    build(root, "native")
    printed, = vendor(root)

    kept = File.join(root, "vendor/fledge/arm64-darwin/greet-1.0.0.tar.gz")
    assert_equal "#{File.realpath(kept)}\n", printed.sub(root, File.realpath(root))
    assert_tells_nothing(kept)
    before = File.binread(kept)

    _, err = vendor(root)
    refute_includes err, "Compiling", "nothing changed, so nothing is compiled"
    assert_equal before, File.binread(kept)

    _, err = build(root, "elsewhere", host: linux)
    assert_includes err, "Using greet 1.0.0 from vendor/fledge/arm64-darwin, compiled earlier\n"
    native, elsewhere = %w[native elsewhere].map { |out| files(File.join(@dir, out, "MyApp-arm64-darwin")) }
    assert_equal native.keys.sort, elsewhere.keys.sort
    differing = native.keys.reject { |path| native[path] == elsewhere[path] }
    assert_empty(differing - Dir.glob("**/built.txt", base: File.join(@dir, "native", "MyApp-arm64-darwin")), "built.txt holds the build's folder, which has another name each time")

    said, status = Open3.capture2e({}, File.join(@dir, "elsewhere/MyApp-arm64-darwin/MyApp"), unsetenv_others: true)
    assert_predicate status, :success?, said
    assert_equal "greet.c\n", said
  end

  def test_a_gem_that_changed_is_compiled_again
    root = project
    vendor(root)
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle/config"), "---\nBUNDLE_BUILD__GREET: \"--with-greeting\"\n")

    _, err = build(root, "native")
    assert_includes err, "was compiled with other build options than Bundler's settings have for greet (build.greet), so this build compiles greet 1.0.0."
    assert_includes err, "Compiling greet 1.0.0 for arm64-darwin with the runtime's Ruby\n"

    _, err = vendor(root)
    assert_includes err, "Compiling greet 1.0.0 for arm64-darwin with the runtime's Ruby\n"
    _, err = build(root, "elsewhere", host: linux)
    assert_includes err, "Using greet 1.0.0"
  end

  # test/fixtures/native_phone's gem is C and C++, in a folder of the
  # project, whose checkout elsewhere has the same files.
  def test_an_ios_project_written_elsewhere_from_what_a_mac_compiled_is_the_one_a_mac_writes
    root = File.join(@dir, "native_phone")
    FileUtils.cp_r(File.expand_path("../fixtures/native_phone", __dir__), root)
    ios_build = -> (out, **more) { run_command(Fledge::CLI::Build, Fledge::CLI::Build::Options.new(out:, path: root), phone: ios, **more) }
    ios_build["native"]

    printed, = vendor(root, phone: ios)

    assert_equal 1, printed.lines.size, printed
    assert_tells_nothing(printed.chomp)
    _, err = vendor(root, phone: ios)
    refute_includes err, "compiling"
    _, err = ios_build["elsewhere", host: linux]
    assert_match(%r{^Using adder \S+ from vendor/fledge/ios, compiled earlier$}, err)
    assert_equal(*%w[native elsewhere].map { |out| files(File.join(@dir, out, "NativePhone-ios")) })
  end
end
