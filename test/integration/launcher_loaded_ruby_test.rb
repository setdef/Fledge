# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../test_helper"
require_relative "../support/launcher_app"

# The macOS and Linux launcher that loads its runtime's shared libruby
# when it starts (runtime/launcher/loaded_ruby.c), compiled with the
# headers of the Ruby running these tests, around a library that stands
# in for libruby: it answers the eight functions of
# runtime/launcher/ruby_api.h, and its ruby_run_node prints what ran.
class LauncherLoadedRubyTest < Minitest::Test
  include LauncherApp

  # The file name the launcher is compiled to open in its app's lib.
  LIBRUBY = "libruby-stand-in.so"

  STAND_IN = <<~C
    #include <stdio.h>
    void ruby_sysinit(int *argc, char ***argv) { (void)argc; (void)argv; }
    void ruby_init_stack(void *address) { (void)address; }
    void ruby_init(void) {}
    void *ruby_options(int argc, char **argv) { static int node; (void)argc; (void)argv; return &node; }
    int ruby_executable_node(void *node, int *status) { (void)node; if (status != NULL) *status = 0; return 1; }
    unsigned long rb_eval_string_protect(const char *code, int *state) { (void)code; *state = 0; return 8; }
    int ruby_run_node(void *node) { (void)node; puts("the stand-in's ruby_run_node ran"); return 0; }
    #ifndef WITHOUT_CLEANUP
    int ruby_cleanup(int status) { return status; }
    #endif
  C

  def test_the_launcher_runs_the_ruby_in_its_apps_lib_from_any_folder
    %w[App bin lib].each do |folder|
      Dir.mktmpdir do |dir|
        launcher = loaded_app(dir, folder:)

        out, err, status = run_for(launcher, seconds: 30)

        assert_equal ["the stand-in's ruby_run_node ran\n", "", 0], [out, err, status.exitstatus], "in a folder named #{folder}"
      end
    end
  end

  def test_an_app_without_its_libruby_says_which_file_is_missing
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      library = File.join(File.dirname(launcher), "lib", LIBRUBY)
      File.delete(library)

      out, err, status = run_for(launcher, seconds: 30)

      assert_equal ["", "Probe: this app is incomplete: #{library} is missing\n", 70], [out, err, status.exitstatus]
    end
  end

  def test_a_libruby_without_one_of_the_functions_says_which
    Dir.mktmpdir do |dir|
      out, err, status = run_for(loaded_app(dir, flags: %w[-DWITHOUT_CLEANUP]), seconds: 30)

      assert_equal ["", "Probe: this app is damaged: its Ruby has no ruby_cleanup\n", 70], [out, err, status.exitstatus]
    end
  end

  def test_a_libruby_the_loader_refuses_says_why
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      library = File.join(File.dirname(launcher), "lib", LIBRUBY)
      File.write(library, "not a library\n")

      out, err, status = run_for(launcher, seconds: 30)

      assert_equal ["", 70], [out, status.exitstatus]
      assert_match(/\AProbe: could not load #{Regexp.escape(library)}: .+\n\z/, err)
    end
  end

  # Fledge in an app built with build-tools: a launcher in tools/fledge,
  # with a fledge.cfg and an app folder of its own, and no Ruby but the
  # app's.
  def test_a_launcher_in_an_apps_tools_folder_runs_the_apps_ruby
    Dir.mktmpdir do |dir|
      out, err, status = run_for(tool_of(loaded_app(dir)), seconds: 30)

      assert_equal ["the stand-in's ruby_run_node ran\n", "", 0], [out, err, status.exitstatus]
    end
  end

  # A copy of the tool's folder elsewhere may have a libruby two folders
  # up that is not its app's, as /usr/local/lib is for /usr/local/bin/x.
  def test_a_tool_outside_its_app_loads_no_ruby
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      moved = File.join(File.dirname(launcher), "bin", "fledge")
      FileUtils.mkdir_p(File.dirname(moved))
      FileUtils.mv(File.dirname(tool_of(launcher)), moved)

      out, err, status = run_for(File.join(moved, "fledge"), seconds: 30)

      assert_equal ["", "fledge: this program runs on the Ruby of the app it came in, and #{moved} is not that app's tools/fledge\n", 66],
        [out, err, status.exitstatus]
    end
  end

  def test_a_tools_folder_of_no_app_loads_no_ruby
    Dir.mktmpdir do |dir|
      tool = tool_of(loaded_app(dir))
      config = File.join(File.dirname(tool, 3), "fledge.cfg")
      File.delete(config)

      out, err, status = run_for(tool, seconds: 30)

      assert_equal ["", "fledge: this program runs on the Ruby of the app it came in, and #{config} is missing\n", 66], [out, err, status.exitstatus]
    end
  end

  def test_a_ruby_anywhere_else_is_refused
    Dir.mktmpdir do |dir|
      tool = tool_of(loaded_app(dir), ruby: "../../..")

      out, err, status = run_for(tool, seconds: 30)

      assert_equal ["", "fledge: this app is damaged: #{File.join(File.dirname(tool), 'fledge.cfg')} names a ruby other than ../..\n", 70],
        [out, err, status.exitstatus]
    end
  end

  # A person who runs a console program on a Mac older than its app's is
  # told so before Ruby starts. The numbers compare as numbers, not text:
  # 27.100 is newer than 27.2. Other systems' apps have no such key, and
  # their launchers ignore it.
  def test_a_mac_older_than_the_apps_says_so_before_ruby_starts
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      config = File.join(File.dirname(launcher), "fledge.cfg")
      newer = [mac_version.to_i, 100].join(".")
      File.write(config, "entry = main.rb\nmacos_minimum = #{newer}\n")

      out, err, status = run_for(launcher, seconds: 30)

      refusal = "Probe: this app needs macOS #{newer} or newer, and this computer has macOS #{mac_version}. Update macOS, then run the app again\n"
      expected = mac? ? ["", refusal, 72] : ["the stand-in's ruby_run_node ran\n", "", 0]
      assert_equal expected, [out, err, status.exitstatus]
    end
  end

  def test_a_mac_as_new_as_the_apps_runs_it
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      config = File.join(File.dirname(launcher), "fledge.cfg")

      ["1.0", mac_version, "#{mac_version}.0"].each do |needed|
        File.write(config, "entry = main.rb\nmacos_minimum = #{needed}\n")
        out, err, status = run_for(launcher, seconds: 30)

        assert_equal ["the stand-in's ruby_run_node ran\n", "", 0], [out, err, status.exitstatus], "needing macOS #{needed}"
      end
    end
  end

  def test_a_macos_that_is_not_a_version_is_damage
    Dir.mktmpdir do |dir|
      launcher = loaded_app(dir)
      config = File.join(File.dirname(launcher), "fledge.cfg")

      ["", "27.", ".27", "27..0", "27.0-beta", "1" * 33].each do |wrong|
        File.write(config, "entry = main.rb\nmacos_minimum = #{wrong}\n")
        out, err, status = run_for(launcher, seconds: 30)

        assert_equal ["", "Probe: this app is damaged: #{config} names a macOS that is not a version\n", 70],
          [out, err, status.exitstatus], "with #{wrong.inspect}"
      end
    end
  end

  private def mac?
    RUBY_PLATFORM.include?("darwin")
  end

  # This computer's macOS version, or, off a Mac, any version.
  private def mac_version
    @mac_version ||= mac? ? Open3.capture2("sysctl", "-n", "kern.osproductversion").first.chomp : "27.2"
  end

  # A copy of +launcher+ in its app's tools/fledge, whose fledge.cfg names
  # +ruby+.
  private def tool_of(launcher, ruby: "../..")
    folder = File.join(File.dirname(launcher), "tools", "fledge")
    FileUtils.mkdir_p(File.join(folder, "app"))
    File.write(File.join(folder, "fledge.cfg"), "entry = main.rb\nruby = #{ruby}\n")
    File.write(File.join(folder, "app", "main.rb"), "")
    FileUtils.cp(launcher, File.join(folder, "fledge"), preserve: true)
    File.join(folder, "fledge")
  end

  # A built app's folder in +dir+, named +folder+: the launcher, linked
  # with nothing of Ruby's, its fledge.cfg and app/main.rb, and the
  # stand-in libruby, compiled with +flags+, in its lib.
  private def loaded_app(dir, folder: "App", flags: [])
    root = File.join(File.realpath(dir), folder)
    FileUtils.mkdir_p([File.join(root, "app"), File.join(root, "lib")])
    File.write(File.join(root, "fledge.cfg"), "entry = main.rb\n")
    File.write(File.join(root, "app", "main.rb"), "")
    stand_in = File.join(dir, "stand_in.c")
    File.write(stand_in, STAND_IN)
    _, err, status = Open3.capture3(@compiler, "-std=gnu11", "-shared", "-fPIC", *flags, stand_in, "-o", File.join(root, "lib", LIBRUBY))
    assert status.success?, err

    darwin = mac?
    os_files = darwin ? %w[documents.c darwin.c] : %w[linux.c]
    sources = (%w[unix.c loaded_ruby.c scrub.c config.c bundler.c] + os_files).map { |file| File.join(LAUNCHER, file) }
    libraries = darwin ? %w[-framework CoreServices -framework Carbon] : %w[-ldl]
    ruby = RbConfig::CONFIG
    launcher = File.join(root, "Probe")
    _, err, status = Open3.capture3(@compiler, "-std=gnu11", "-I", LAUNCHER, "-isystem", ruby.fetch("rubyhdrdir"),
      "-isystem", ruby.fetch("rubyarchhdrdir"), "-DFLEDGE_LIBRUBY=\"#{LIBRUBY}\"", *sources, *libraries, "-o", launcher)
    assert status.success?, err
    launcher
  end
end
