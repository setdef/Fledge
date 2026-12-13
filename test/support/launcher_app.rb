# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# The macOS and Linux launcher (runtime/launcher/unix.c) in tests that
# compile it or run it. A test class that includes this has a C compiler,
# and can unpack this computer's runtime, whose launcher loads the
# runtime's shared libruby, around an app the test writes.
module LauncherApp
  LAUNCHER = File.expand_path("../../runtime/launcher", __dir__)

  def setup
    skip "the Windows launcher reads its environment from Windows, not environ" if Gem.win_platform?
    @compiler = RbConfig::CONFIG.fetch("CC").split.first
    skip "no C compiler (#{@compiler}) on this computer" unless system(@compiler, "--version", out: File::NULL, err: File::NULL)
  end

  def teardown
    FileUtils.rm_rf(@runtime_dir) if @runtime_dir
    super
  end

  # +source+ compiled as a program called +name+ in +dir+, with +sources+
  # and +flags+ beside it.
  def compile(dir, name, source, sources = [], flags = [])
    File.write(File.join(dir, "#{name}.c"), source)
    program = File.join(dir, name)
    _, err, status = Open3.capture3(@compiler, "-std=gnu11", "-Wall", "-Werror", File.join(dir, "#{name}.c"), *sources,
      *flags, "-o", program)
    assert status.success?, err
    program
  end

  # The folder of this computer's runtime, from FLEDGE_RUNTIME_DIR or
  # tmp/runtime, unpacked as +folder+ in a folder of its own, with a
  # fledge.cfg for app/main.rb (plus +config+), and that file's +main+.
  # Skips the test when the computer has no runtime, unless
  # FLEDGE_REQUIRE_RUNTIME is set, as CI sets it on every platform with
  # one, which fails it.
  def unpack_runtime(main = "", config: "", folder: "App")
    runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    archive = File.join(runtimes, Fledge::Runtimes.file_name(Fledge::Platform.local))
    unless File.file?(archive)
      message = "no runtime for #{Fledge::Platform.local} in #{runtimes}"
      ENV["FLEDGE_REQUIRE_RUNTIME"] ? flunk(message) : skip(message)
    end

    @runtime_dir = File.realpath(Dir.mktmpdir("launcher-runtime"))
    Fledge::Archive.unpack(archive, into: @runtime_dir)
    root = File.join(@runtime_dir, folder)
    File.rename(Dir.glob(File.join(@runtime_dir, "*")).first.to_s, root)
    File.write(File.join(root, "fledge.cfg"), "entry = main.rb\n#{config}")
    FileUtils.mkdir_p(File.join(root, "app"))
    File.write(File.join(root, "app", "main.rb"), main)
    root
  end

  # Runs +program+ with +arguments+ and +options+ for Process.spawn, and
  # returns its standard output, its standard error, and its status,
  # failing the test when it has not exited within +seconds+.
  def run_for(program, *, seconds:, **)
    Dir.mktmpdir do |dir|
      out = File.join(dir, "out")
      err = File.join(dir, "err")
      pid = Process.spawn(program, *, out:, err:, in: File::NULL, **)
      deadline = Time.now + seconds
      until (done = Process.wait2(pid, Process::WNOHANG))
        if Time.now > deadline
          Process.kill("KILL", pid)
          Process.wait(pid)
          flunk "the program did not exit within #{seconds} seconds: #{File.read(err)}"
        end
        sleep 0.1
      end
      [File.read(out), File.read(err), done.last]
    end
  end
end
