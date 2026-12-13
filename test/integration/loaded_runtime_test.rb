# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../test_helper"

# The launcher of this computer's runtime, in FLEDGE_RUNTIME_DIR or
# tmp/runtime, where it loads the runtime's shared libruby when it starts
# (runtime/launcher/loaded_ruby.c), run on an app laid out beside it.
class LoadedRuntimeTest < Minitest::Test
  def setup
    skip "the Windows launcher loads Ruby's DLL, as windows.c does" if Gem.win_platform?
    runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    archive = File.join(runtimes, Fledge::Runtimes.file_name(Fledge::Platform.local))
    skip "no runtime for #{Fledge::Platform.local} in #{runtimes}" unless File.file?(archive)

    @dir = File.realpath(Dir.mktmpdir("loaded-runtime"))
    Fledge::Archive.unpack(archive, into: @dir)
    @root = File.join(@dir, "bin")
    File.rename(Dir.glob(File.join(@dir, "*")).first.to_s, @root)
    skip "this runtime's launcher holds libruby" if Dir.glob(File.join(@root, "lib", "libruby.{so.*,*.dylib}")).empty?

    File.write(File.join(@root, "fledge.cfg"), "entry = main.rb\n")
    FileUtils.mkdir_p(File.join(@root, "app"))
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # Ruby takes its prefix from the folder of the file that holds libruby,
  # lib/, whose parent is the app's folder, here named bin.
  def test_an_app_in_a_folder_named_bin_takes_its_ruby_from_that_folder
    out, err, status = run_app(<<~'RUBY')
      require "json"
      puts RbConfig::CONFIG["prefix"], $LOADED_FEATURES.grep(%r{/json\.rb\z}).first.to_s.start_with?("#{RbConfig::CONFIG["prefix"]}/lib/ruby/")
    RUBY

    assert_equal ["#{@root}\ntrue\n", "", 0], [out, err, status.exitstatus]
  end

  # A gem's extension may name no libruby at all, as a precompiled gem's
  # often doesn't, and take Ruby's functions from the process: the
  # launcher loads libruby so that they are there for it.
  def test_an_extension_that_names_no_libruby_finds_rubys_functions
    headers = Dir.glob(File.join(@root, "include", "ruby-*")).first.to_s
    arch = Dir.glob(File.join(headers, "*")).find { |path| File.directory?(path) && File.basename(path) != "ruby" }.to_s
    source = File.join(@dir, "unlinked.c")
    File.write(source, <<~C)
      #include <ruby.h>
      static VALUE greeting(VALUE self) { (void)self; return rb_str_new_cstr("Ruby's functions, from the launcher's libruby"); }
      void Init_unlinked(void) { rb_define_global_function("greeting", greeting, 0); }
    C
    unresolved = RUBY_PLATFORM.include?("darwin") ? %w[-undefined dynamic_lookup] : []
    extension = File.join(@root, "app", "unlinked.#{RbConfig::CONFIG.fetch('DLEXT')}")
    _, err, status = Open3.capture3(RbConfig::CONFIG.fetch("CC").split.first, "-shared", "-fPIC", "-isystem", headers, "-isystem", arch,
      *unresolved, source, "-o", extension)
    assert status.success?, err

    out, err, status = run_app("require_relative 'unlinked'\nputs greeting\n")

    assert_equal ["Ruby's functions, from the launcher's libruby\n", "", 0], [out, err, status.exitstatus]
  end

  private def run_app(main)
    File.write(File.join(@root, "app", "main.rb"), main)
    Open3.capture3({ "LC_ALL" => "C.UTF-8" }, File.join(@root, "launcher"), unsetenv_others: false)
  end
end
