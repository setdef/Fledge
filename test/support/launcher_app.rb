# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# The macOS and Linux launcher (runtime/launcher/unix.c), compiled with
# the Ruby running a test, around an app the test writes, for tests that
# run the launcher itself. That Ruby is built load-relative, as a
# runtime's is, so the launcher finds its standard library through a lib
# beside it that links to that Ruby's own. A test class that includes
# this has a C compiler and a launcher to compile.
module LauncherApp
  LAUNCHER = File.expand_path("../../runtime/launcher", __dir__)

  def setup
    skip "the Windows launcher reads its environment from Windows, not environ" if Gem.win_platform?
    @compiler = RbConfig::CONFIG.fetch("CC").split.first
    skip "no C compiler (#{@compiler}) on this computer" unless system(@compiler, "--version", out: File::NULL, err: File::NULL)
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

  # A built app's folder in +dir+, named +folder+, whose program runs
  # +main+: the launcher, its fledge.cfg (plus +config+), its app/main.rb
  # and the other +files+ of its app folder, and its Ruby's lib. The
  # program links as Ruby's own ruby does (template/Makefile.in, the
  # $(PROGRAM) rule, at 4.1.0-preview1): Ruby's LDFLAGS first, which name
  # the folders of the libraries its MAINLIBS link, then libruby and those
  # libraries.
  def compile_app(dir, main, config: "", files: {}, folder: "App")
    ruby = RbConfig::CONFIG
    root = File.join(dir, folder)
    FileUtils.mkdir_p(File.join(root, "app"))
    File.symlink(ruby.fetch("libdir"), File.join(root, "lib"))
    File.write(File.join(root, "fledge.cfg"), "entry = main.rb\n#{config}")
    File.write(File.join(root, "app", "main.rb"), main)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(root, "app", path)))
      File.write(File.join(root, "app", path), content)
    end
    darwin = RUBY_PLATFORM.include?("darwin")
    os_files = darwin ? %w[documents.c darwin.c] : %w[linux.c]
    sources = (%w[unix.c linked_ruby.c scrub.c config.c bundler.c locale.c] + os_files).map { |file| File.join(LAUNCHER, file) }
    program = File.join(root, "Probe")
    libraries = "#{ruby.fetch('LIBRUBYARG')} #{ruby.fetch('LIBS')} #{ruby.fetch('MAINLIBS', '')}".split
    libraries += %w[-framework CoreServices -framework Carbon] if darwin
    _, err, status = Open3.capture3(@compiler, "-std=gnu11", "-I", LAUNCHER, "-isystem", ruby.fetch("rubyhdrdir"),
      "-isystem", ruby.fetch("rubyarchhdrdir"), *ruby.fetch("LDFLAGS").split, *sources, "-L", ruby.fetch("libdir"), *libraries,
      "-Wl,-rpath,#{ruby.fetch('libdir')}", "-rdynamic", "-lpthread", "-o", program)
    assert status.success?, err
    program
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
