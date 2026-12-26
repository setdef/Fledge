# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require_relative "support/stand_in_program"
require "fledge/native_build/cross_ruby"

# How Fledge::NativeBuild::CrossRuby aims a gem's build at another platform,
# and what it says of one that fails, with a stand-in for the Ruby of this
# computer's runtime that runs what it is given with this process's Ruby.
class NativeBuildCrossRubyTest < Minitest::Test
  # The runtimes of this computer and of the target, by platform.
  StandInRuntimes = Data.define(:files) do
    def archive(platform) = files.fetch(platform.name)
    def linux_floor(_platform) = nil
    def check_computer(_computer, _platform) = nil
  end

  # What gives a build its compilers: here, only their name.
  class StandInTools
    def name = "stand-in 1"
    def environment(ruby, path) = { "PATH" => "#{ruby}/tools#{File::PATH_SEPARATOR}#{path}", "LD" => "target-ld", "AS" => "target-as", "FLEDGE_TRIPLE" => "target-triple" }
  end

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @computer = Fledge::Platform.local
    @target = Fledge::Platform.find(@computer.windows? ? "x86_64-linux" : "x64-mingw-ucrt")
    @work = File.join(@dir, "work")
    @ruby = cross_ruby
  end

  # What compiles on @computer for @target, whose runtime holds +links+.
  def cross_ruby(links: nil)
    files = { @computer => ["computer", nil], @target => ["target", links] }.to_h { |platform, (name, known)| [platform.name, runtime(platform, name, known)] }
    Fledge::NativeBuild::CrossRuby.new(target: @target, computer: @computer, tools: StandInTools.new, logs: File.join(@dir, "logs"),
      runtimes: StandInRuntimes.new(files), work: @work, log: StringIO.new, env: developers)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A developer's environment that would have a build take this computer's
  # libraries, and another compiler.
  def developers
    ENV.to_h.merge("LIBRARY_PATH" => "/opt/lib", "CPATH" => "/opt/include", "PKG_CONFIG_PATH" => "/opt/lib/pkgconfig", "CC" => "ccache cc",
      "CFLAGS" => "-march=native", "SOURCE_DATE_EPOCH" => "1")
  end

  # The archive of a runtime whose rbconfig.rb is this Ruby's, for
  # +platform+.
  def runtime(platform, name, links)
    top = File.join(@dir, name, "fledge-runtime")
    prefix = prefix(platform, top)
    StandInProgram.write(File.join(prefix, "bin", platform.executable("ruby")), "$0 = ARGV.shift\nload $0\n") if platform == @computer
    arch = File.join(prefix, "lib", "ruby", "4.1.0", platform.name)
    FileUtils.mkdir_p([arch, File.join(prefix, "bin"), File.join(prefix, "lib", "ruby", "gems", "4.1.0+5")])
    File.write(File.join(arch, "rbconfig.rb"), <<~RUBY)
      module RbConfig
        CONFIG = #{RbConfig::CONFIG.merge('arch' => platform.name).inspect}
        MAKEFILE_CONFIG = CONFIG.transform_values(&:dup)
        def self.ruby = "none"
        def self.expand(value, _config = CONFIG) = value
      end
    RUBY
    Fledge::Archive.pack(top, to: File.join(@dir, "#{name}.tar.gz"), known: links)
  end

  def prefix(platform, top)
    platform.windows? ? File.join(top, "ruby") : top
  end

  # The folder of the target's Ruby, once a build has unpacked it.
  def targets
    prefix(@target, File.join(@work, "target", "fledge-runtime"))
  end

  # A script that answers the environment and the RbConfig it ran with.
  ANSWER = <<~RUBY
    require "json"
    plan = JSON.parse(File.read(ARGV.fetch(0)))
    File.write(plan.fetch("result"), JSON.generate([ENV.to_h, RbConfig::CONFIG["arch"]]))
  RUBY

  def test_a_build_finds_the_targets_headers_and_libraries_and_none_of_this_computers
    env, arch = @ruby.run([], source: ANSWER)

    assert_equal @target.name, arch
    assert_equal [File.join(targets, "include"), File.join(targets, "lib", "pkgconfig")], env.values_at("CPATH", "PKG_CONFIG_LIBDIR")
    assert_empty env.slice("LIBRARY_PATH", "PKG_CONFIG_PATH", "CC", "CFLAGS")
    assert env.fetch("PATH").start_with?("#{targets}/tools#{File::PATH_SEPARATOR}")
  end

  # The target's extensions can't load here, so what a build requires of a
  # runtime's bundled gems, such as rake, comes from this computer's.
  def test_a_build_requires_gems_of_this_computers_runtime
    env, = @ruby.run([], source: ANSWER)

    own = File.join(prefix(@computer, File.join(@work, "ruby", "fledge-runtime")), "lib", "ruby", "gems", "4.1.0+5")
    assert_equal [File.join(@work, "gems"), own], env.fetch("GEM_PATH").split(File::PATH_SEPARATOR)
  end

  # What a compiler or a linker records of the time is the same in every
  # build.
  def test_every_build_has_one_time
    env, = @ruby.run([], source: ANSWER)

    assert_equal "315619200", env.fetch("SOURCE_DATE_EPOCH")
  end

  # A Linux runtime's libruby.so is a link, which the linker reads, and a
  # Windows account may not make one.
  def test_a_windows_computer_unpacks_a_linux_runtime_with_a_copy_in_the_place_of_each_link
    @computer = Fledge::Platform.find("x64-mingw-ucrt")
    @target = Fledge::Platform.find("x86_64-linux")
    lib = File.join(@dir, "target", "fledge-runtime", "lib")
    FileUtils.mkdir_p(lib)
    File.write(File.join(lib, "libruby.so.4.1"), "ruby")
    link = { "lib/libruby.so" => Fledge::Entry.symlink("lib/libruby.so", "libruby.so.4.1") }

    cross_ruby(links: link).run([], source: ANSWER)

    assert_equal ["file", "ruby"], [File.ftype(File.join(targets, "lib", "libruby.so")), File.read(File.join(targets, "lib", "libruby.so"))]
  end

  # Compiles a gem whose extconf.rb prints 30 lines, looks for a library
  # that isn't there, and fails, and returns the error's message.
  def failure
    extconf = <<~'RUBY'
      module MakeMakefile
        def have_library(library) = false
      end
      include MakeMakefile
      $stdout.sync = true
      have_library("pq")
      30.times { |line| puts "line #{line}" }
      File.write("mkmf.log", "lld: error: unable to find library -lpq\n")
      abort "\t--with-pq-dir\nno pq\n\tfrom extconf.rb:9:in '<main>'"
    RUBY
    gem = FakeGem.build(@dir, "stubborn", "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => extconf })
    error = assert_raises(Fledge::GemError) { @ruby.run([{ "gem" => gem.path, "build_args" => [] }]) }
    assert_equal ["stubborn"], error.gems
    error.message
  end

  # The build's folder goes, with the logs that RubyGems and mkmf leave
  # there, so the message has the end of them and says where all of it is.
  def test_a_gem_that_does_not_compile_is_told_of_by_the_end_of_its_output
    lines = failure.lines(chomp: true)

    log = File.join(@dir, "logs", "stubborn-1.0.0-#{@target}.log")
    assert_equal "gem stubborn-1.0.0's extension did not compile for #{@target}. Its build's output ends:", lines.first
    assert_includes lines, "  line 29"
    assert_includes lines, "  no pq"
    refute_includes lines, "  line 0"
    refute_includes lines.join("\n"), "--with-pq-dir"
    refute_includes lines.join("\n"), "from extconf.rb"
    refute_includes lines.join("\n"), "Gem files will remain installed"
    assert_includes lines, "All of it is in #{log}."
    assert_includes lines, "Its extconf.rb looked for pq and didn't find it. fledge gives a gem compiled for #{@target} no library of this " \
      "computer's, which couldn't load there."
    text = File.read(log)
    assert_includes text, "line 0\n"
    assert_includes text, "stubborn-1.0.0.mkmf.log:\n\nlld: error: unable to find library -lpq\n"
  end
end
