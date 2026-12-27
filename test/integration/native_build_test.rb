# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/gems"
require_relative "../support/git_repos"
require_relative "../support/loopback_server"
require_relative "../support/short_path"
require "etc"
require "open3"
require "stringio"

# fledge build compiling a gem's C extension on this computer, for this
# computer's platform, against the real runtime's own Ruby and nothing
# else: a gem that publishes only its source,
# served by a real gem server, with build options from the project's
# .bundle/config, and the same gem from git. Its extconf.rb checks for a
# function with have_func, as nokogiri's does, whose test program mkmf
# links against Ruby's own library, which only the runtime gives. Then
# the built app runs.
#
# The runtime comes from FLEDGE_RUNTIME_DIR, or from tmp/runtime, where
# rake runtime writes it. Without it the test skips, unless
# FLEDGE_REQUIRE_RUNTIME is set, as CI sets it.
class NativeBuildTest < Minitest::Test
  EXTCONF = <<~RUBY
    require "mkmf"
    greeting = arg_config("--with-greeting", "hello")
    abort "mkmf links no program against the runtime's Ruby" unless have_func("rb_str_new_cstr", "ruby.h")
    $defs << %(-DGREETING=\\\\"\#{greeting}\\\\")
    create_makefile("greeter/greeter")
  RUBY

  SOURCE = <<~C
    #include <ruby.h>

    static VALUE greet(VALUE self) { return rb_str_new_cstr(GREETING); }

    void Init_greeter(void) { rb_define_singleton_method(rb_define_module("Greeter"), "greet", greet, 0); }
  C

  FILES = {
    "ext/greeter/extconf.rb" => EXTCONF,
    "ext/greeter/greeter.c" => SOURCE,
    "lib/greeter.rb" => "require \"greeter/greeter\"\n",
    "LICENSE" => "greeter is MIT\n",
  }.freeze

  # A gem whose build leaves its compiled file beside its sources in
  # ext/greet, outside its require paths, and whose Ruby loads it by that
  # path: the shape of a gem whose Rakefile builds a library for ffi with
  # ffi-compiler, which leaves it in ext/ARCH-OS for ffi_lib to open by
  # its path (scrypt 3.1.0, llhttp-ffi 0.5.1), or whose Rakefile leaves
  # it in ext/ (rdkafka 0.31.0). Here the file is a C extension mkmf
  # builds, which Ruby's require opens as ffi_lib would open a library.
  GREET = {
    "ext/greet/extconf.rb" => "require \"mkmf\"\ncreate_makefile(\"greet\")\n",
    "ext/greet/greet.c" => <<~C,
      #include <ruby.h>

      static VALUE greet(VALUE self) { return rb_str_new_cstr("hello from ext"); }

      void Init_greet(void) { rb_define_singleton_method(rb_define_module("Greet"), "greet", greet, 0); }
    C
    "lib/greet.rb" => "require_relative \"../ext/greet/greet\"\n",
    "LICENSE" => "greet is MIT\n",
  }.freeze

  # The Rakefile that builds it, as ffi-compiler's CompileTask does:
  # in its own folder, ignoring the RUBYARCHDIR RubyGems passes.
  GREET_RAKEFILE = <<~RUBY
    library = "greet/greet.\#{RbConfig::CONFIG['DLEXT']}"
    file "greet/Makefile" => "greet/extconf.rb" do
      Dir.chdir("greet") { ruby "extconf.rb" }
    end
    file library => "greet/Makefile" do
      Dir.chdir("greet") { sh "make" }
    end
    task default: library
  RUBY

  # The extconf.rb that builds it while it configures, and writes a
  # Makefile that installs nothing, as libusb 0.8.0's writes its own.
  GREET_EXTCONF = <<~RUBY
    Dir.chdir("greet") do
      system(RbConfig.ruby, "extconf.rb", exception: true)
      system("make", exception: true)
    end
    File.write("Makefile", "all:\\nclean:\\ninstall:\\n")
  RUBY

  # greeter in Rust, whose Makefile runs cargo with none of what rb_sys or
  # RubyGems' own cargo builder adds to a link, such as the folder of
  # Ruby's library. Its greeting is what its panic leaves once caught, so
  # it needs an unwinder. It has no dependencies, so cargo fetches nothing.
  # A preview of Ruby loads no extension without a ruby_abi_version equal
  # to the RUBY_ABI_VERSION of its headers, and a release, whose headers
  # have none, asks for no such function.
  RUST = {
    "ext/greeter/extconf.rb" => <<~RUBY,
      header = File.join(RbConfig::CONFIG.fetch("rubyhdrdir"), "ruby/internal/abi.h")
      File.write("abi_version", File.read(header)[/^#define RUBY_ABI_VERSION (\\d+)/, 1] || "0")
      File.write("Makefile", <<~MAKE)
        all:
        \tcargo build --release
        clean:
        \tcargo clean
        install:
        \tmkdir -p $(DESTDIR)$(sitearchdir)/greeter
        \tcp target/release/libgreeter.so $(DESTDIR)$(sitearchdir)/greeter/greeter.so
      MAKE
    RUBY
    "ext/greeter/Cargo.toml" => "[package]\nname = \"greeter\"\nversion = \"1.0.0\"\nedition = \"2021\"\n\n[lib]\ncrate-type = [\"cdylib\"]\n",
    "ext/greeter/src/lib.rs" => <<~RUST,
      use std::ffi::{c_char, c_int, c_ulong};

      extern "C" {
          fn rb_define_module(name: *const c_char) -> c_ulong;
          fn rb_define_singleton_method(on: c_ulong, name: *const c_char, body: extern "C" fn(c_ulong) -> c_ulong, arity: c_int);
          fn rb_str_new_cstr(text: *const c_char) -> c_ulong;
      }

      extern "C" fn greet(_: c_ulong) -> c_ulong {
          let caught = std::panic::catch_unwind(|| std::panic::resume_unwind(Box::new(())));
          let greeting = if caught.is_err() { c"hello after a panic" } else { c"no panic" };
          unsafe { rb_str_new_cstr(greeting.as_ptr()) }
      }

      #[no_mangle]
      pub extern "C" fn ruby_abi_version() -> u64 {
          include_str!("../abi_version").parse().unwrap()
      }

      #[no_mangle]
      pub extern "C" fn Init_greeter() {
          unsafe { rb_define_singleton_method(rb_define_module(c"Greeter".as_ptr()), c"greet".as_ptr(), greet, 0) }
      }
    RUST
    "lib/greeter.rb" => "require \"greeter/greeter\"\n",
    "LICENSE" => "greeter is MIT\n",
  }.freeze

  # greeter with an extconf.rb that also writes data beside the gem's
  # root, outside its require paths, which the gem's Ruby reads by its
  # path: RubyGems leaves it there, so bundle exec reads it.
  TABLE = FILES.merge(
    "ext/greeter/extconf.rb" => "#{EXTCONF}FileUtils.mkdir_p(File.join(__dir__, '../../data'))\n" \
      "File.write(File.join(__dir__, '../../data/table.txt'), \"from the build\\n\")\n",
    "lib/greeter.rb" => "require \"greeter/greeter\"\nmodule Greeter; TABLE = File.read(File.expand_path(\"../data/table.txt\", __dir__)); end\n",
  ).freeze

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    name = Fledge::Runtimes.file_name(@platform)
    unless File.file?(File.join(@runtimes, name))
      message = "no #{name} in #{@runtimes}; run bundle exec rake runtime"
      flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
      skip message
    end
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, ".git"))
    @routes = {}
    @server = LoopbackServer.new(@routes)
  rescue Fledge::Error => e
    flunk e.message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip e.message
  end

  def teardown
    @server&.stop
    FileUtils.rm_rf(@dir) if @dir
  end

  def build(root)
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"))
    status = Dir.chdir(@dir) { Fledge::CLI::Build.new(out:, err:, env:).call([File.join(root, "exe/my_app")]) }
    [status, err.string]
  end

  # Runs the built app with nothing of this computer's Ruby around it: on
  # Windows, which needs the rest of the environment, without the variables
  # bundle exec sets for the Ruby that runs the tests, which a Ruby the app
  # starts would otherwise load beside its own Bundler.
  def run_app
    folder = File.join(@dir, "dist", "MyApp-#{@platform}")
    scrubbed = ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }
    out, status = Open3.capture2e({ "PATH" => ENV.fetch("PATH") }.merge(scrubbed), File.join(folder, @platform.executable("MyApp")),
      unsetenv_others: !Gem.win_platform?)
    [out, status, folder]
  end

  def program(root)
    File.write(File.join(root, "exe", "my_app"), "require \"greeter\"\nputs Greeter.greet\n")
  end

  # The app's gem folder, named for its Ruby's library (4.1.0+5).
  def gem_dir(folder)
    found = Dir.glob(File.join(folder, @platform.windows? ? "ruby/lib/ruby/gems/*" : "lib/ruby/gems/*"))
    assert_equal 1, found.size, "one gem folder in #{folder}"
    found.first.to_s
  end

  def test_a_gem_with_only_its_source_compiles_with_its_build_options_and_runs
    greeter = FakeGem.build(@dir, "greeter", "1.0.0", files: FILES, extensions: ["ext/greeter/extconf.rb"])
    @routes["/gems/#{greeter.file_name}"] = [200, {}, File.binread(greeter.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greeter" => ">= 0" }, locked: [greeter], remote: @server.url("/"))
    program(root)
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\nBUNDLE_BUILD__GREETER: \"--with-greeting=bonjour\"\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "bonjour\n", out
    gems = gem_dir(folder)
    extensions = Dir.glob(File.join(gems, "extensions", "*", "*", "greeter-1.0.0"))
    assert_equal 1, extensions.size
    assert_path_exists File.join(extensions.first, "gem.build_complete")
    refute_path_exists File.join(extensions.first, "gem_make.out"), "the build's log holds the build machine's paths"
    refute_path_exists File.join(gems, "build_info", "greeter-1.0.0.info"), "the options a gem was built with are the developer's"
    left = Dir.children(File.join(gems, "gems/greeter-1.0.0/ext/greeter"))
    assert_includes left, "greeter.c"
    refute_includes left, "Makefile", "the Makefile holds the build machine's paths"
    assert_equal 1, Dir.glob(File.join(folder, @platform.windows? ? "ruby/lib/*.dll.a" : "lib/{libruby*-static.a,libruby.so,libruby.*.dylib}")).size,
      "the runtime's own library to link against, which mkmf's checks read, ships as the runtime holds it"
    assert_path_exists File.join(folder, @platform.windows? ? "ruby/include" : "include"), "Ruby's headers ship, for require \"mkmf\""
    compiled = Dir.glob(File.join(gems, "gems/greeter-1.0.0/lib/greeter/greeter.*")).first.to_s
    assert_no_folder_outside_the_app(Dir.glob(File.join(gems, "**/greeter.#{RbConfig::CONFIG['DLEXT']}")), expected: 2)
    return unless @platform.os == "darwin"

    minimum = Fledge::Binary.read([compiled]).fetch(compiled).macos_minimum
    assert_operator Gem::Version.new(minimum), :<=, Gem::Version.new(Fledge::Platform::MACOS_MINIMUM)
    held = File.binread(compiled)
    [Dir.home, Dir.tmpdir, File.realpath(Dir.tmpdir)].each { |mine| refute_includes held, mine, "the compiled file tells of the computer that compiled it" }
  end

  # The run paths of each of +paths+, the app's compiled files, which
  # name no folder outside the app: none absolute, and, on macOS, none an
  # LC_RPATH either, where the files are Mach-O. +expected+ is how many
  # compiled files the app holds, so that finding none fails.
  def assert_no_folder_outside_the_app(paths, expected:)
    return if @platform.windows?
    assert_equal expected, paths.size, "the app's compiled files"
    binaries = Fledge::Binary.read(paths)
    assert_equal paths.size, binaries.size
    binaries.each do |path, binary|
      assert_empty binary.rpaths.grep_v(%r{\A(?:\$ORIGIN|\$\{ORIGIN\}|@loader_path)(?:/|\z)}), "#{path} has a folder outside the app in its run paths"
    end
  end

  # The floor of the opt-in runtime, which is glibc 2.28 on each Linux
  # platform, so that a computer that can compile what these tests need is
  # past it on each: ARM64's default runtime has glibc 2.39's.
  def floor = @platform.linux_floor(opt_in: true)

  # Has +root+'s project opt in, or skips where this computer has no opt-in
  # runtime to build it on.
  def opt_in(root)
    name = Fledge::Runtimes.file_name(@platform, opt_in: true)
    unless File.file?(File.join(@runtimes, name))
      message = "no #{name} in #{@runtimes}; run bundle exec rake \"runtime[#{@platform},optin]\""
      flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
      skip message
    end
    File.write(File.join(root, "fledge.kdl"), "#{Fledge::Config::AdditionalLicenseObligations::EXAMPLE}\n")
  end

  # A gem compiled on a Linux whose glibc is newer than the runtime's
  # floor needs that glibc where it calls a function glibc added since,
  # here arc4random, which glibc 2.36 added. The app runs where that
  # glibc is, so the build ships it, and says plainly what the app now
  # needs and how to lower it.
  def test_a_gem_compiled_against_a_newer_glibc_than_the_floor_ships_and_the_build_says_what_the_app_needs
    skip "only Linux with glibc has a glibc floor" unless floor
    host = Etc.confstr(Etc::CS_GNU_LIBC_VERSION).to_s[/\d+(?:\.\d+)+/].to_s
    skip "this computer's glibc, #{host}, has no arc4random, which glibc 2.36 added" if Gem::Version.new(host) < Gem::Version.new("2.36")
    source = SOURCE.sub("#include <ruby.h>\n", "#include <ruby.h>\n#include <stdlib.h>\n")
      .sub("rb_str_new_cstr(GREETING)", "(arc4random() | 1) ? rb_str_new_cstr(GREETING) : Qnil")
    greeter = FakeGem.build(@dir, "greeter", "1.0.0", files: FILES.merge("ext/greeter/greeter.c" => source), extensions: ["ext/greeter/extconf.rb"])
    @routes["/gems/#{greeter.file_name}"] = [200, {}, File.binread(greeter.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greeter" => ">= 0" }, locked: [greeter], remote: @server.url("/"))
    opt_in(root)
    program(root)

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "hello\n", out
    compiled = Dir.glob(File.join(gem_dir(folder), "gems/greeter-1.0.0/lib/greeter/greeter.so")).first.to_s
    needs = Fledge::Binary.read([compiled]).fetch(compiled).glibc_minimum.to_s
    assert_operator Gem::Version.new(needs), :>=, Gem::Version.new("2.36"), "the premise: the compiled file needs a glibc newer than the floor"
    assert_includes err, "fledge build: warning: greeter 1.0.0's lib/greeter/greeter.so needs glibc #{needs}, so the app for " \
      "#{@platform} runs only on Linux with glibc #{needs} or newer, where Fledge's runtime runs on glibc #{floor.glibc} and later."
    assert_includes err, "build the app on a Linux with an older glibc, such as AlmaLinux 8, to lower that."
  end

  # A compiler targets the libstdc++ of the computer it runs on as it
  # does glibc, and std::to_chars on a double, which GCC 11's libstdc++
  # added (GLIBCXX_3.4.29), needs nothing newer of glibc than the floor:
  # the only warning is the libstdc++ one, naming the version.
  def test_a_gem_compiled_against_a_newer_libstdcxx_than_the_floor_ships_and_the_build_says_what_the_file_needs
    skip "only Linux with glibc has a libstdc++ floor" unless floor
    version, = Open3.capture2e("c++", "-dumpversion")
    skip "this computer's GCC, #{version.strip}, has no std::to_chars for a double, which GCC 11 added" if version.to_i < 11
    source = <<~CPP
      #include <ruby.h>
      #include <charconv>

      static VALUE shorten(VALUE self, VALUE number)
      {
          char buffer[64];
          auto done = std::to_chars(buffer, buffer + sizeof buffer, NUM2DBL(number));
          return rb_str_new(buffer, done.ptr - buffer);
      }

      extern "C" void Init_shorty(void)
      {
          rb_define_singleton_method(rb_define_module("Shorty"), "shorten", RUBY_METHOD_FUNC(shorten), 1);
      }
    CPP
    files = {
      "ext/shorty/extconf.rb" => "require \"mkmf\"\ncreate_makefile(\"shorty/shorty\")\n",
      "ext/shorty/shorty.cc" => source,
      "lib/shorty.rb" => "require \"shorty/shorty\"\n",
      "LICENSE" => "shorty is MIT\n",
    }
    shorty = FakeGem.build(@dir, "shorty", "1.0.0", files:, extensions: ["ext/shorty/extconf.rb"])
    @routes["/gems/#{shorty.file_name}"] = [200, {}, File.binread(shorty.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "shorty" => ">= 0" }, locked: [shorty], remote: @server.url("/"))
    opt_in(root)
    File.write(File.join(root, "exe", "my_app"), "require \"shorty\"\nputs Shorty.shorten(0.1 + 0.2)\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "0.30000000000000004\n", out
    compiled = Dir.glob(File.join(gem_dir(folder), "gems/shorty-1.0.0/lib/shorty/shorty.so")).first.to_s
    versions = Fledge::Binary.read([compiled]).fetch(compiled).symbol_versions
    assert_operator Gem::Version.new(versions.fetch("GLIBCXX")), :>, Gem::Version.new(floor.libstdcxx.fetch("GLIBCXX")), "the premise"
    assert_includes err, "fledge build: warning: shorty 1.0.0's lib/shorty/shorty.so needs GLIBCXX_#{versions.fetch('GLIBCXX')} of libstdc++, so the app " \
      "for #{@platform} may not start on a Linux with glibc #{floor.glibc}"
    refute_includes err, "needs glibc"
  end

  # rustc links a shared library against GCC's libgcc_s.so.1, which a musl
  # Linux need not have, so Linkage refuses a file that needs it.
  def test_a_rust_gem_that_calls_cargo_itself_ships_with_gccs_unwinder_linked_in_on_musl
    skip "a Linux with glibc has libgcc_s.so.1, and macOS and Windows have no such library" unless @platform.libraries == "linux-musl"
    greeter = FakeGem.build(@dir, "greeter", "1.0.0", files: RUST, extensions: ["ext/greeter/extconf.rb"])
    @routes["/gems/#{greeter.file_name}"] = [200, {}, File.binread(greeter.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greeter" => ">= 0" }, locked: [greeter], remote: @server.url("/"))
    program(root)

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, = run_app
    assert_equal ["hello after a panic\n", true], [out, ran.success?]
  end

  # A gem whose extconf.rb fails, as rugged's does without CMake, shows
  # what RubyGems' own `gem install` shows: the build's output, which
  # holds the cause. Fledge adds one plain sentence naming the gem, and
  # none of the Ruby backtrace of the child process that compiled it.
  def test_a_gem_whose_extension_fails_shows_its_build_output_and_a_sentence_naming_it_and_no_backtrace
    files = { "lib/broken.rb" => "# broken\n", "ext/broken/extconf.rb" => "abort \"ERROR: libbroken is required to build broken.\"\n" }
    broken = FakeGem.build(@dir, "broken", "1.0.0", files:, extensions: ["ext/broken/extconf.rb"])
    @routes["/gems/#{broken.file_name}"] = [200, {}, File.binread(broken.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "broken" => ">= 0" }, locked: [broken], remote: @server.url("/"))
    program(root)

    status, err = build(root)

    refute_equal 0, status, err
    assert_includes err, "ERROR: libbroken is required to build broken."
    assert_match(/gem broken-1\.0\.0's extension did not compile for #{Regexp.escape(@platform.to_s)}/, err)
    refute_match(/\.rb:\d+:in /, err, "no backtrace of Fledge's compile script or RubyGems")
    refute_includes err, "Gem::Ext::BuildError"
  end

  # The build's work folder is named by its long names where TMPDIR names
  # it by its 8.3 name, as Windows' TMP does for a user folder whose name
  # is no 8.3 name: mini_portile2, which nokogiri's extconf.rb uses,
  # escapes a path for a POSIX shell and runs it through cmd.exe, where
  # the short name's escaped tilde names no file. This gem's extconf.rb
  # refuses a short name in the folder it runs in.
  def test_a_gem_compiles_in_a_folder_named_by_its_long_names_whatever_tmpdir_says
    long = File.join(@dir, "longtemporaryfolder")
    FileUtils.mkdir_p(long)
    short = ShortPath.of(long)
    skip "no 8.3 names here: off Windows, or 8.3 names are turned off on #{@dir}'s volume" unless short
    extconf = "abort \"compiled in \#{Dir.pwd}\" if Dir.pwd.match?(/~\\d/)\n#{EXTCONF}"
    greeter = FakeGem.build(@dir, "greeter", "1.0.0", files: FILES.merge("ext/greeter/extconf.rb" => extconf), extensions: ["ext/greeter/extconf.rb"])
    @routes["/gems/#{greeter.file_name}"] = [200, {}, File.binread(greeter.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greeter" => ">= 0" }, locked: [greeter], remote: @server.url("/"))
    program(root)

    status, err = with_tmpdir(short) { build(root) }

    assert_equal 0, status, err
    out, ran, = run_app
    assert_predicate ran, :success?, out
    assert_equal "hello\n", out
  end

  def test_a_library_a_rakefile_builds_outside_its_require_paths_ships_where_its_ruby_loads_it
    assert_ships_greet("ext/Rakefile" => GREET_RAKEFILE)
  end

  def test_a_library_an_extconf_builds_outside_its_require_paths_ships_where_its_ruby_loads_it
    assert_ships_greet("ext/extconf.rb" => GREET_EXTCONF)
  end

  # Builds an app whose gem greet is built by +build+ (its one extension,
  # by path, and the file's contents), and runs it.
  def assert_ships_greet(build)
    greet = FakeGem.build(@dir, "greet", "1.0.0", files: GREET.merge(build), extensions: build.keys)
    @routes["/gems/#{greet.file_name}"] = [200, {}, File.binread(greet.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "greet" => ">= 0" }, locked: [greet], remote: @server.url("/"))
    File.write(File.join(root, "exe", "my_app"), "require \"greet\"\nputs Greet.greet\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_equal ["hello from ext\n", true], [out, ran.success?]
    shipped = Dir.children(File.join(gem_dir(folder), "gems", "greet-1.0.0", "ext", "greet"))
    assert_empty ["extconf.rb", "greet.c", "greet.#{RbConfig::CONFIG['DLEXT']}"] - shipped, "what the gem has and its build left ships"
    assert_empty shipped & ["Makefile", "greet.#{RbConfig::CONFIG['OBJEXT']}"], "no make clean ran in ext/greet, and neither file is for the app"
  end

  def with_tmpdir(folder)
    previous = ENV.fetch("TMPDIR", nil)
    ENV["TMPDIR"] = folder
    yield
  ensure
    ENV["TMPDIR"] = previous
  end

  def test_a_git_gem_compiles_where_bundler_keeps_it_and_runs
    repo, revision = FakeRepo.write(@dir, "Greeters", gems: { "greeter" => FILES }, extensions: { "greeter" => ["ext/greeter/extconf.rb"] })
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"),
      gemfile: "gem \"greeter\", git: #{repo.inspect}, branch: \"trunk\", glob: \"gems/*/*.gemspec\"\n", lock_dependencies: ["greeter!"])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  greeter (1.0)\n")
    File.write(lock, "GIT\n  remote: #{repo}\n  revision: #{revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n" \
      "    greeter (1.0)\n\n#{text}")
    program(root)

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "hello\n", out
    scope = "Greeters-#{revision[0, 12]}"
    built = Dir.glob(File.join(gem_dir(folder), "bundler/gems/extensions/*/*/#{scope}-greeter/gem.build_complete"))
    assert_equal 1, built.size, "Bundler's own extensions folder for a git gem"
  end

  # A project whose Gemfile takes greeter from the folder +path+ (relative
  # to the project), holding +files+ at @dir/+folder+. +stale+ is a file
  # the developer compiled there for their own Ruby, in the gem's lib.
  # +unlisted+ are files in the folder that its gemspec does not list,
  # such as a submodule's. +development+ is a gem from the test's server
  # that greeter's gemspec lists as a development dependency, which the
  # project's Gemfile and lockfile name too.
  def path_project(path:, folder:, stale: nil, files: FILES, unlisted: {}, development: nil)
    source = File.join(@dir, folder)
    files.merge(stale || {}, unlisted).each do |file, content|
      FileUtils.mkdir_p(File.dirname(File.join(source, file)))
      File.write(File.join(source, file), content)
    end
    File.write(File.join(source, "greeter.gemspec"), <<~GEMSPEC)
      Gem::Specification.new do |s|
        s.name = "greeter"
        s.version = "1.0"
        s.summary = "A path gem for Fledge's tests"
        s.authors = ["Fledge"]
        s.files = #{files.keys.inspect}
        s.extensions = ["ext/greeter/extconf.rb"]
        #{development ? "s.add_development_dependency #{development.name.inspect}, #{development.version.inspect}" : ''}
      end
    GEMSPEC
    gemfile = "gem \"greeter\", path: #{path.inspect}\n#{development ? "gem #{development.name.inspect}, #{development.version.inspect}\n" : ''}"
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [*development], remote: @server.url("/"),
      gemfile:, lock_dependencies: ["greeter!", *(development && "#{development.name} (= #{development.version})")])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  greeter (1.0)\n")
    File.write(lock, "PATH\n  remote: #{path}\n  specs:\n    greeter (1.0)\n\n#{text}")
    program(root)
    root
  end

  # Bundler compiles no path gem's extension, so bundle exec loads what the
  # developer compiled; the built app has the runtime's Ruby, so Fledge
  # compiles it, and it ships in Bundler's place for a copy of a gem from
  # outside the project. The original folder is gone by the time it runs.
  def test_a_path_gem_outside_the_project_with_an_extension_compiles_and_ships_in_bundlers_copy
    root = path_project(path: "../greeter", folder: "greeter")

    status, err = build(root)

    assert_equal 0, status, err
    FileUtils.rm_rf(File.join(@dir, "greeter"))
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "hello\n", out
    copy = File.join(folder, "app", "vendor", "cache", "greeter")
    assert_path_exists File.join(copy, "ext/greeter/greeter.c")
    assert_includes File.read(File.join(copy, "greeter.gemspec")), "s.name = \"greeter\""
    refute_path_exists File.join(copy, "ext/greeter/Makefile"), "the Makefile holds the build machine's paths"
    assert_empty Dir.glob(File.join(copy, "ext/greeter/*.#{RbConfig::CONFIG['OBJEXT']}")), "no object of the build ships"
  end

  # A gem can build only in its repository, from files its gemspec does
  # not list: Lota's extconf.rb compiles LÖVE from vendor/love, a git
  # submodule, and links libraries a task built under tmp/. Under bundle
  # exec, a path gem's extension is whatever its developer built in that
  # folder, and its Ruby can read any file there, so Fledge builds it
  # from the folder as the developer has it, and ships the folder, with
  # what the build wrote.
  def test_a_path_gems_extension_builds_from_files_in_its_folder_that_its_gemspec_does_not_list
    greeting = 'File.read(File.join(__dir__, "../../vendor/greeting.txt")).strip'
    files = FILES.merge("ext/greeter/extconf.rb" => EXTCONF.sub('"hello"', greeting))
    root = path_project(path: "../greeter", folder: "greeter", files:, unlisted: { "vendor/greeting.txt" => "hello-from-the-folder\n" })

    status, err = build(root)

    assert_equal 0, status, err
    FileUtils.rm_rf(File.join(@dir, "greeter"))
    out, ran, folder = run_app
    assert_equal ["hello-from-the-folder\n", true], [out, ran.success?]
    copy = File.join(folder, "app", "vendor", "cache", "greeter")
    assert_path_exists File.join(copy, "vendor", "greeting.txt"), "a file the gemspec does not list builds the extension, and ships"
    assert_path_exists File.join(copy, "lib", "greeter", "greeter.#{RbConfig::CONFIG['DLEXT']}"), "the extension the build installed ships"
  end

  # Lota's extconf.rb activates Rice, which its gemspec lists as a
  # development dependency, as gem install --development installs one
  # before it builds the gem. A lockfile that locks it has it installed
  # for the build.
  def test_an_extension_that_activates_a_development_dependency_the_lockfile_locks_compiles
    helper = FakeGem.build(@dir, "helper", "1.0.0", files: { "lib/helper.rb" => "module Helper; GREETING = 'hello-from-helper'; end\n" })
    @routes["/gems/#{helper.file_name}"] = [200, {}, File.binread(helper.path)]
    files = FILES.merge("ext/greeter/extconf.rb" => "gem \"helper\", \"1.0.0\"\nrequire \"helper\"\n#{EXTCONF.sub('"hello"', 'Helper::GREETING')}")
    root = path_project(path: "../greeter", folder: "greeter", files:, development: helper)

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, = run_app
    assert_equal ["hello-from-helper\n", true], [out, ran.success?]
  end

  # The gems of one folder, greeter among them, whose extconf.rb takes its
  # greeting from the gem helper, a dependency with +files+ that is beside
  # it. No Bundler is there when it runs, so RubyGems has to find helper.
  def folder_of_gems(files:, extensions: [])
    greeter = FILES.merge("ext/greeter/extconf.rb" => "require \"helper\"\n#{EXTCONF.sub('"hello"', 'Helper::GREETING')}")
    folder, = FakeRepo.write(@dir, "Greeters", gems: { "greeter" => greeter, "helper" => files },
      extensions: { "greeter" => ["ext/greeter/extconf.rb"], "helper" => extensions })
    gemspec = File.join(folder, "gems", "greeter", "greeter.gemspec")
    File.write(gemspec, File.read(gemspec).sub(/^end$/, "  spec.add_dependency \"helper\"\nend"))
    FakeRepo.git(folder, "-c", "user.name=Fledge", "-c", "user.email=fledge@example.com", "commit", "--quiet", "-am", "Need helper")
    folder
  end

  # A project that takes those gems as +gemfile+, lines of its Gemfile,
  # and +source+, the sections of its lockfile, say.
  def project_of(gemfile, source)
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"), gemfile:,
      lock_dependencies: ["greeter!", "helper!"])
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "#{source}\n#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  greeter (1.0)\n  helper (1.0)\n")}")
    program(root)
    root
  end

  # What #project_of takes for greeter and helper in the folder +path+.
  def taken_by_path(path)
    [
      "gem \"greeter\", path: \"#{path}/greeter\"\ngem \"helper\", path: \"#{path}/helper\"\n",
      "PATH\n  remote: #{path}/greeter\n  specs:\n    greeter (1.0)\n      helper\n\nPATH\n  remote: #{path}/helper\n  specs:\n    helper (1.0)\n",
    ]
  end

  def test_an_extension_that_requires_a_git_gem_the_app_locks_compiles
    folder = folder_of_gems(files: { "lib/helper.rb" => "module Helper; GREETING = 'hello-from-helper'; end\n" })
    source = "git: #{folder.inspect}, branch: \"trunk\", glob: \"gems/*/*.gemspec\""
    root = project_of("gem \"greeter\", #{source}\ngem \"helper\", #{source}\n",
      "GIT\n  remote: #{folder}\n  revision: #{FakeRepo.git(folder, 'rev-parse', 'HEAD').strip}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n" \
        "    greeter (1.0)\n      helper\n    helper (1.0)\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, = run_app
    assert_equal ["hello-from-helper\n", true], [out, ran.success?]
  end

  def test_an_extension_that_requires_a_compiled_path_gem_compiles
    compiled = FILES.to_h { |path, content| [path.gsub("greeter", "helper"), content.gsub("greeter", "helper").gsub("Greeter", "Helper")] }
    folder_of_gems(extensions: ["ext/helper/extconf.rb"],
      files: compiled.merge("lib/helper.rb" => "require \"helper/helper\"\nHelper::GREETING = \"\#{Helper.greet}-from-helper\"\n"))
    root = project_of(*taken_by_path("../Greeters/gems"))

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_equal ["hello-from-helper\n", true], [out, ran.success?]
    assert_empty Dir.glob("**/gems/helper-1.0", base: folder), "the copy that the build required stays behind"
  end

  # A gem in the project with nothing to compile ships with the project's
  # files, so nothing but the extension needs it from the build.
  def test_an_extension_that_requires_a_gem_in_the_project_compiles
    folder = folder_of_gems(files: { "lib/helper.rb" => "module Helper; GREETING = 'hello-from-helper'; end\n" })
    FileUtils.mkdir_p(File.join(@dir, "my_app"))
    FileUtils.mv(File.join(folder, "gems"), File.join(@dir, "my_app"))
    root = project_of(*taken_by_path("gems"))

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_equal ["hello-from-helper\n", true], [out, ran.success?]
    assert_equal ["app/gems/helper/lib/helper.rb"], Dir.glob("**/helper.rb", base: folder)
  end

  def test_a_file_a_gems_build_writes_outside_its_require_paths_ships_where_its_ruby_reads_it
    root = path_project(path: "../greeter", folder: "greeter", files: TABLE)
    File.write(File.join(root, "exe", "my_app"), "require \"greeter\"\nputs Greeter.greet, Greeter::TABLE\n")

    status, err = build(root)

    assert_equal 0, status, err
    FileUtils.rm_rf(File.join(@dir, "greeter"))
    out, ran, folder = run_app
    assert_equal ["hello\nfrom the build\n", true], [out, ran.success?]
    assert_path_exists File.join(folder, "app", "vendor", "cache", "greeter", "data", "table.txt")
  end

  def test_a_path_gem_inside_the_project_with_an_extension_replaces_what_the_developer_compiled_for_their_ruby
    extension = RbConfig::CONFIG["DLEXT"]
    stale = "lib/greeter/greeter.#{extension}"
    root = path_project(path: "gems/greeter", folder: "my_app/gems/greeter", stale: { stale => "compiled for another Ruby" })

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "hello\n", out
    refute_equal "compiled for another Ruby", File.binread(File.join(folder, "app", "gems", "greeter", stale))
  end

  # Under bundle exec a gem's executables are in the bundle's bin folder,
  # as RubyGems wrote them. A built app has them in the runtime's bin
  # folder, written by the runtime's own RubyGems like the runtime's own,
  # which find the runtime's ruby beside them.
  def test_a_gems_executables_ship_in_the_runtimes_bin_folder_and_run_without_ruby_on_path
    cli = FakeGem.build(@dir, "tool", "1.0.0", executables: ["tool-cli"],
      files: { "lib/tool.rb" => "module Tool; def self.name = 'tool'; end\n", "exe/tool-cli" => "#!/usr/bin/env ruby\nrequire 'tool'\nputs \"tool-cli says \#{Tool.name}\"\n" })
    @routes["/gems/#{cli.file_name}"] = [200, {}, File.binread(cli.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "tool" => ">= 0" }, locked: [cli], remote: @server.url("/"))
    File.write(File.join(root, "exe", "my_app"), "puts IO.popen([File.join(Gem.bindir, Gem.win_platform? ? 'tool-cli.bat' : 'tool-cli')], &:read)\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "tool-cli says tool\n", out
    stub = File.read(File.join(folder, @platform.windows? ? "ruby/bin" : "bin", "tool-cli"))
    refute_includes stub, @dir, "the build machine's paths stay behind"
    refute_match(/Successfully built RubyGem|^\s*File: tool-1\.0\.0\.gem$/, err, "RubyGems' report of packing the gem stays out of the build's log")
  end

  # A person whose account's name is outside ASCII has a temporary
  # folder so named, where fledge build works. RubyGems 4.1's
  # own YAML parser gives a packed gem's names as BINARY strings, and on
  # Windows File.expand_path reads a BINARY name, and the folder it
  # expands against, in code page 1252 whatever the system's is
  # (win32/file.c, code_page), which writes "日本" as "??" and "ü" as a
  # byte that is not UTF-8. Off Windows, where a path is its bytes, this
  # passed before the build read gems' metadata with Psych.
  def test_a_gems_executables_are_written_in_a_temporary_folder_named_outside_ascii
    cli = FakeGem.build(@dir, "tool", "1.0.0", executables: ["tool-cli"],
      files: { "lib/tool.rb" => "", "exe/tool-cli" => "#!/usr/bin/env ruby\nputs 'tool-cli ran'\n" })
    @routes["/gems/#{cli.file_name}"] = [200, {}, File.binread(cli.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "tool" => ">= 0" }, locked: [cli], remote: @server.url("/"))
    File.write(File.join(root, "exe", "my_app"), "puts IO.popen([File.join(Gem.bindir, Gem.win_platform? ? 'tool-cli.bat' : 'tool-cli')], &:read)\n")
    tmp = File.join(@dir, "Jürgen 日本")
    FileUtils.mkdir_p(tmp)

    status, err = with_tmpdir(tmp) do
      assert_equal File.expand_path(tmp), Dir.tmpdir, "the build works in #{tmp}"
      build(root)
    end

    assert_equal 0, status, err
    out, ran, = run_app
    assert_equal ["tool-cli ran\n", true], [out, ran.success?]
  end

  # A gem's executable, and a file it reads, named outside ASCII ship and
  # run, built in a temporary folder named outside ASCII too, as a
  # Japanese developer's may be. RubyGems 4.1's own YAML parser gives
  # the executables' names of a packed gem as BINARY strings, which hold
  # UTF-8 bytes, so on any system Gem::Installer#generate_bin cannot join
  # one to a folder named outside ASCII (Encoding::CompatibilityError),
  # and JSON writes no BINARY string that is not ASCII.
  def test_a_gems_executable_named_outside_ascii_ships_and_runs
    exe = "#!/usr/bin/env ruby\nputs File.read(File.join(__dir__, '..', 'data', '日本語.txt'), encoding: 'UTF-8')\n"
    cli = FakeGem.build(@dir, "nihon", "1.0.0", executables: ["日本"], files: { "lib/nihon.rb" => "", "data/日本語.txt" => "日本語\n", "exe/日本" => exe })
    @routes["/gems/#{cli.file_name}"] = [200, {}, File.binread(cli.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "nihon" => ">= 0" }, locked: [cli], remote: @server.url("/"))
    File.write(File.join(root, "exe", "my_app"), "print IO.popen([File.join(Gem.bindir, Gem.win_platform? ? '日本.bat' : '日本')], &:read).unpack1('H*')\n")
    tmp = File.join(@dir, "日本")
    FileUtils.mkdir_p(tmp)

    status, err = with_tmpdir(tmp) do
      assert_equal File.expand_path(tmp), Dir.tmpdir, "the build works in #{tmp}"
      build(root)
    end

    assert_equal 0, status, err
    out, ran, = run_app
    assert_equal ["日本語\n".unpack1("H*"), true], [out, ran.success?]
  end

  def test_a_path_gems_executables_ship_too_and_a_runtime_gems_stay_the_runtimes
    source = File.join(@dir, "my_app", "gems", "tool")
    FileUtils.mkdir_p(File.join(source, "exe"))
    File.write(File.join(source, "exe", "tool-cli"), "#!/usr/bin/env ruby\nputs 'from a path gem'\n")
    File.chmod(0o755, File.join(source, "exe", "tool-cli"))
    File.write(File.join(source, "tool.gemspec"), "Gem::Specification.new { |s| s.name = 'tool'; s.version = '1.0'; s.summary = 'x'; " \
      "s.authors = ['x']; s.files = ['exe/tool-cli']; s.bindir = 'exe'; s.executables = ['tool-cli', 'rake'] }\n")
    File.write(File.join(source, "exe", "rake"), "#!/usr/bin/env ruby\nputs 'not the runtime rake'\n")
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], gemfile: "gem \"tool\", path: \"gems/tool\"\n", lock_dependencies: ["tool!"])
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "PATH\n  remote: gems/tool\n  specs:\n    tool (1.0)\n\n#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  tool (1.0)\n")}")
    File.write(File.join(root, "exe", "my_app"), "puts IO.popen([File.join(Gem.bindir, Gem.win_platform? ? 'tool-cli.bat' : 'tool-cli')], &:read)\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    assert_equal "from a path gem\n", out
    refute_includes File.read(File.join(folder, @platform.windows? ? "ruby/bin" : "bin", "rake")), "not the runtime rake"
  end

  # What a program prints of the bundle it and the Rubies it starts set up.
  BUNDLES = <<~'RUBY'
    require "kept"
    Bundler.require
    script = 'print %w[kept tool linter outside inside].select { |name| Gem.loaded_specs.key?(name) }.join(" ")'
    commands = {
      "itself" => [RbConfig.ruby, "-e", script],
      "bundler/setup" => [RbConfig.ruby, "-e", "Bundler.reset!; require 'bundler/setup'; #{script}"],
      "bundle exec" => [RbConfig.ruby, "-S", "bundle", "exec", "ruby", "-e", script],
      "bundle check" => [RbConfig.ruby, "-S", "bundle", "check"],
    }
    commands.each do |name, command|
      said = IO.popen(command, err: [:child, :out], &:read)
      puts "#{name}: #{$?.success?} #{said.lines.last.to_s.strip}"
    end
  RUBY

  # Adds to the lockfile FakeProject wrote in +root+ the source +git+ and
  # a path source for each of +paths+, with the +checksums+ entries of
  # their gems, in the order Bundler writes them: the git source, the path
  # sources by their paths, "../outside" before the project's "." and
  # "gems/inside" after it, and the checksums by name. Bundler rewrites a
  # lockfile in any other order, which a frozen bundle check refuses.
  def lock_in_bundlers_order(root, git:, paths:, checksums:)
    lock = File.join(root, "Gemfile.lock")
    project, rest = File.read(lock).split(/(?=^GEM$)/, 2)
    outside, inside = paths.map { |name, path| "PATH\n  remote: #{path}\n  specs:\n    #{name} (1.0)\n\n" }
    rest = rest.sub(/^CHECKSUMS\n((?:  .*\n)+)/) do
      "CHECKSUMS\n#{[*Regexp.last_match(1).lines, *checksums.map { |name| "  #{name} (1.0)\n" }].sort.join}"
    end
    File.write(lock, [git, outside, project, inside, rest].join)
  end

  # A group the app leaves out may hold a gem from a gem server, from git,
  # or from a folder in or outside the project, none of which the app has.
  # Nothing that sets up the app's bundle may ask for one: not the
  # launcher, a Ruby the app starts, bundle exec, or bundle check.
  def test_an_app_without_another_groups_gems_sets_up_its_bundle_wherever_they_come_from
    kept = FakeGem.build(@dir, "kept", "1.0.0", files: { "lib/kept.rb" => "" })
    tool = FakeGem.build(@dir, "tool", "1.0.0", files: { "lib/tool.rb" => "" })
    [kept, tool].each { |gem| @routes["/gems/#{gem.file_name}"] = [200, {}, File.binread(gem.path)] }
    repo, revision = FakeRepo.write(@dir, "Checks", gems: { "linter" => { "lib/linter.rb" => "" } })
    paths = { "outside" => "../outside", "inside" => "gems/inside" }
    gemfile = <<~GEMFILE
      gem "kept", "1.0.0"
      group :check do
        gem "tool", "1.0.0"
        gem "linter", git: #{repo.inspect}, branch: "trunk", glob: "gems/*/*.gemspec"
        #{paths.map { |name, path| "gem #{name.inspect}, path: #{path.inspect}" }.join("\n  ")}
      end
    GEMFILE
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [kept, tool], remote: @server.url("/"),
      gemfile:, lock_dependencies: ["kept (= 1.0.0)", "tool (= 1.0.0)", "linter!", "outside!", "inside!"])
    paths.each do |name, path|
      folder = File.expand_path(path, root)
      FileUtils.mkdir_p(File.join(folder, "lib"))
      File.write(File.join(folder, "lib", "#{name}.rb"), "")
      File.write(File.join(folder, "#{name}.gemspec"), "Gem::Specification.new { |s| s.name = #{name.inspect}; s.version = '1.0'; " \
        "s.summary = 'x'; s.authors = ['x']; s.files = ['lib/#{name}.rb'] }\n")
    end
    lock_in_bundlers_order(root, git: "GIT\n  remote: #{repo}\n  revision: #{revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n    linter (1.0)\n\n",
      paths:, checksums: %w[linter outside inside])
    File.write(File.join(root, "exe", "my_app"), BUNDLES)

    status, err = build(root)

    assert_equal 0, status, err
    assert_includes err, "Leaving out the gem group check."
    FileUtils.rm_rf([repo, File.join(@dir, "outside")])
    out, ran, folder = run_app
    assert_predicate ran, :success?, out
    lines = [
      "itself: true kept",
      "bundler/setup: true kept",
      "bundle exec: true kept",
      "bundle check: true The Gemfile's dependencies are satisfied",
    ]
    assert_equal lines, out.lines(chomp: true)
    refute_path_exists File.join(folder, "app", "vendor", "cache", "outside")
    assert_empty Dir.glob(File.join(gem_dir(folder), "{gems/tool-*,bundler/gems/*}"))
  end

  def test_a_git_gems_executables_ship_in_the_runtimes_bin_folder
    files = { "lib/tool.rb" => "", "exe/tool-cli" => "#!/usr/bin/env ruby\nputs 'from a git gem'\n" }
    repo, revision = FakeRepo.write(@dir, "Tools", gems: { "tool" => files }, executables: { "tool" => ["tool-cli"] })
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"),
      gemfile: "gem \"tool\", git: #{repo.inspect}, branch: \"trunk\", glob: \"gems/*/*.gemspec\"\n", lock_dependencies: ["tool!"])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  tool (1.0)\n")
    File.write(lock, "GIT\n  remote: #{repo}\n  revision: #{revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n" \
      "    tool (1.0)\n\n#{text}")
    File.write(File.join(root, "exe", "my_app"), "puts IO.popen([File.join(Gem.bindir, Gem.win_platform? ? 'tool-cli.bat' : 'tool-cli')], &:read)\n")

    status, err = build(root)

    assert_equal 0, status, err
    out, ran, = run_app
    assert_predicate ran, :success?, out
    assert_equal "from a git gem\n", out
  end

  # The extension that three gems build alike: the runtime's Ruby links
  # it with mkmf's run path to the folder it was built in, and its
  # extconf.rb adds a folder of the developer's computer, a folder
  # relative to the working directory, and one relative to the file.
  ALIKE = <<~'RUBY'
    require "mkmf"
    origin = RUBY_PLATFORM.include?("darwin") ? "@loader_path/ok" : "'$$ORIGIN/ok'"
    $LDFLAGS << " -Wl,-rpath,/opt/builder/lib -Wl,-rpath,relative/dir -Wl,-rpath,#{origin}"
    create_makefile("NAME/NAME")
  RUBY

  # The files of a gem named +name+ whose extension ALIKE builds.
  def alike_files(name)
    {
      "ext/#{name}/extconf.rb" => ALIKE.gsub("NAME", name),
      "ext/#{name}/#{name}.c" => "#include <ruby.h>\n\nvoid Init_#{name}(void) {}\n",
      "lib/#{name}.rb" => "require \"#{name}/#{name}\"\n",
      "LICENSE" => "#{name} is MIT\n",
      "test/Foo.class" => "#{[0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52].pack('C*').b}a Java class file, which begins as a universal Mach-O file does",
    }
  end

  # A path gem named +name+ in @dir/+folder+, whose extension ALIKE builds.
  def alike_path_gem(name, folder)
    files = alike_files(name)
    files.each do |file, content|
      FileUtils.mkdir_p(File.dirname(File.join(@dir, folder, file)))
      File.write(File.join(@dir, folder, file), content)
    end
    File.write(File.join(@dir, folder, "#{name}.gemspec"), <<~GEMSPEC)
      Gem::Specification.new do |s|
        s.name = #{name.inspect}
        s.version = "1.0"
        s.summary = "A path gem for Fledge's tests"
        s.authors = ["Fledge"]
        s.files = #{files.keys.inspect}
        s.extensions = ["ext/#{name}/extconf.rb"]
      end
    GEMSPEC
  end

  # A gem in a folder of the project, one outside it, and one from git,
  # all built alike, ship with the run paths relative to their files and
  # no other, as the how-to says of every compiled file of every gem, and
  # a Java class file in each ships as it is.
  def test_a_gem_ships_without_the_run_paths_of_this_computer_wherever_it_is
    skip "a Windows app's compiled files have no run paths" if @platform.windows?
    alike_path_gem("inside", "my_app/gems/inside")
    alike_path_gem("outside", "outside")
    repo, revision = FakeRepo.write(@dir, "Gitted", gems: { "gitted" => alike_files("gitted") }, extensions: { "gitted" => ["ext/gitted/extconf.rb"] })
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"),
      gemfile: "gem \"inside\", path: \"gems/inside\"\ngem \"outside\", path: \"../outside\"\n" \
        "gem \"gitted\", git: #{repo.inspect}, branch: \"trunk\", glob: \"gems/*/*.gemspec\"\n",
      lock_dependencies: %w[inside! outside! gitted!])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  inside (1.0)\n  outside (1.0)\n  gitted (1.0)\n")
    File.write(lock, "GIT\n  remote: #{repo}\n  revision: #{revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n    gitted (1.0)\n\n" \
      "PATH\n  remote: gems/inside\n  specs:\n    inside (1.0)\n\nPATH\n  remote: ../outside\n  specs:\n    outside (1.0)\n\n#{text}")

    status, err = build(root)

    assert_equal 0, status, err
    folder = File.join(@dir, "dist", "MyApp-#{@platform}")
    relative = (@platform.os == "darwin") ? "@loader_path/ok" : "$ORIGIN/ok"
    %w[inside outside gitted].each do |name|
      compiled = Dir.glob(File.join(folder, "**", "#{name}.#{RbConfig::CONFIG['DLEXT']}"))
      refute_empty compiled, "#{name}'s compiled files"
      assert_equal alike_files(name).fetch("test/Foo.class"), File.binread(Dir.glob(File.join(folder, "**", "#{name}*", "test", "Foo.class")).first.to_s)
      Fledge::Binary.read(compiled).each do |path, binary|
        assert_includes binary.rpaths, relative, path
        assert_empty binary.rpaths.grep_v(%r{\A(?:\$ORIGIN|\$\{ORIGIN\}|@loader_path)(?:/|\z)}), "#{path} has a folder outside the app in its run paths"
      end
    end
  end

  # A shared library as a C compiler makes it, with a run path that is a
  # folder of the computer that built it.
  def compile_with_run_path(path)
    source = "#{path}.c"
    File.write(source, "int pre(void) { return 1; }\n")
    flags = (@platform.os == "darwin") ? %W[-bundle -mmacosx-version-min=#{@platform.macos_minimum}] : %w[-shared -fPIC]
    out, status = Open3.capture2e("cc", *flags, "-Wl,-rpath,/opt/builder/lib", "-o", path, source)
    assert_predicate status, :success?, out
  ensure
    FileUtils.rm_f(source)
  end

  # A gem in a folder of the project, with no extension and no executable,
  # whose only compiled file its developer made: it gives Fledge nothing
  # to build or write, and its file ships with the project's, so the gem
  # goes through the steps of every gem with a compiled file to ship it
  # as the how-to says.
  def test_a_gem_in_the_project_with_only_a_compiled_file_ships_it_without_the_run_paths_of_this_computer
    skip "a Windows app's compiled files have no run paths" if @platform.windows?
    folder = File.join(@dir, "my_app/gems/pre")
    FileUtils.mkdir_p(File.join(folder, "lib"))
    File.write(File.join(folder, "lib/pre.rb"), "")
    File.write(File.join(folder, "pre.gemspec"), "Gem::Specification.new { |s| s.name = \"pre\"; s.version = \"1.0\"; s.summary = \"x\"; s.authors = [\"Fledge\"] }\n")
    compile_with_run_path(File.join(folder, "lib/pre.#{RbConfig::CONFIG['DLEXT']}"))
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"),
      gemfile: "gem \"pre\", path: \"gems/pre\"\n", lock_dependencies: %w[pre!])
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "PATH\n  remote: gems/pre\n  specs:\n    pre (1.0)\n\n#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  pre (1.0)\n")}")

    status, err = build(root)

    assert_equal 0, status, err
    compiled = Dir.glob(File.join(@dir, "dist", "MyApp-#{@platform}", "**", "pre.#{RbConfig::CONFIG['DLEXT']}"))
    refute_empty compiled
    Fledge::Binary.read(compiled).each do |path, binary|
      refute_includes binary.rpaths, "/opt/builder/lib", path
      assert_empty binary.rpaths.grep_v(%r{\A(?:\$ORIGIN|\$\{ORIGIN\}|@loader_path)(?:/|\z)}), "#{path} has a folder outside the app in its run paths"
    end
  end

  # The project is itself the gem its Gemfile names, and the gem has a C
  # extension, so its folder is a gem's whose compiled files are cleaned,
  # and the folder the build goes to, inside it and not ignored by git,
  # holds the first build's compiled files. Cleaning changes the bytes of
  # files the app ships anyway, and adds none: the second app has the
  # files of the first, whichever folder the builds go to.
  def test_a_second_build_of_a_gem_shaped_project_with_an_extension_ships_the_files_of_the_first
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: {}, locked: [], remote: @server.url("/"))
    FileUtils.mkdir_p(File.join(root, "ext/my_app"))
    File.write(File.join(root, "ext/my_app/extconf.rb"), "require \"mkmf\"\ncreate_makefile(\"my_app/my_app\")\n")
    File.write(File.join(root, "ext/my_app/my_app.c"), "#include <ruby.h>\n\nvoid Init_my_app(void) {}\n")
    gemspec = File.join(root, "my_app.gemspec")
    File.write(gemspec, File.read(gemspec).sub("  spec.executables", "  spec.extensions = [\"ext/my_app/extconf.rb\"]\n  spec.executables"))
    FileUtils.rm_rf(File.join(@dir, ".git"))
    FakeRepo.git(root, "init", "--quiet", "--initial-branch=trunk")
    ["dist", "built apps"].each do |out|
      folder = File.join(root, out, "MyApp-#{@platform}")
      lists = Array.new(2) do
        out_io = StringIO.new
        err = StringIO.new
        env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"))
        status = Dir.chdir(root) { Fledge::CLI::Build.new(out: out_io, err:, env:).call(["--out", out, "exe/my_app"]) }
        assert_equal 0, status, err.string
        Dir.glob("**/*", File::FNM_DOTMATCH, base: File.join(folder, "app")).sort
      end

      assert_equal lists.first, lists.last, "the second app in #{out} has the first's files"
      assert_empty lists.last.grep(%r{\A(?:dist|built apps)/}), "no build of the app in the app"
    end
  end
end
