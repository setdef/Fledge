# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"
require_relative "../tasks/ci_plan"
require_relative "../tasks/cross_gems"
require_relative "../tasks/step_inputs"
require "bundler"
require "digest"
require "stringio"

# The app that tasks/cross_gems.rb has one system compile the gems of, and
# the app's system load, with a stand-in for fledge build and for the app
# it writes, and the files its CI check reads.
class CrossGemsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @computer = Fledge::Platform.local
    @log = StringIO.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A CrossGems whose fledge build notes its arguments and environment in
  # +builds+ and exits with +status+.
  def cross_gems(builds = [], status: 0)
    fledge_build = lambda do |arguments, env:, log:|
      builds << [arguments, env]
      status
    end
    CrossGems.new(computer: @computer, log: @log, fledge_build:)
  end

  # An archive of an app whose program runs +source+.
  def app(source)
    top = File.join(@dir, "app", "CrossGems-#{@computer}")
    StandInProgram.write(File.join(top, @computer.executable("CrossGems")), source)
    archive = File.join(@dir, "app.tar.gz")
    Fledge::Archive.pack(top, to: archive)
    archive
  end

  # Puts the file +name+ into the cache of downloads, and returns its pin.
  def cached(name)
    sha256 = Digest::SHA256.hexdigest(name)
    FileUtils.mkdir_p(File.join(@dir, "cache", sha256))
    File.write(File.join(@dir, "cache", sha256, name), name)
    { "url" => "https://example.invalid/#{name}", "sha256" => sha256, "size" => 1 }
  end

  def test_fetching_puts_llvm_mingw_and_the_system_files_of_each_linux_in_the_folder
    pins = File.join(@dir, "pins.yml")
    system_files = File.join(@dir, "system_files.yml")
    File.write(pins, { "llvm-mingw-for-gems" => { "version" => "1", "hosts" => { @computer.name => cached("llvm-mingw-1.tar.xz") } } }.to_yaml)
    musl = { "version" => "1", "targets" => { "aarch64-linux-musl" => cached("musl.tar.gz"), "x86_64-linux-musl" => cached("other.tar.gz") } }
    File.write(system_files, { "debian-for-gems" => { "x86_64-linux" => [cached("libc6.deb"), cached("libgcc1.deb")] }, "musl-for-gems" => musl }.to_yaml)
    folder = File.join(@dir, "folder")

    cross_gems.fetch(folder, "x64-mingw-ucrt", "x86_64-linux", "aarch64-linux-musl", pins:, system_files:, cache: DownloadCache.new(File.join(@dir, "cache")))

    assert_equal %w[libc6.deb libgcc1.deb llvm-mingw-1.tar.xz musl.tar.gz], Dir.children(folder).sort
    Dir.children(folder).each { |name| assert_equal name, File.read(File.join(folder, name)) }
  end

  # FLEDGE_RUNTIME_DIR keeps the build from every server Fledge itself
  # asks, and the proxy, where nothing listens, from any other.
  def test_each_target_is_built_from_the_folder_alone_with_no_server_in_reach
    builds = []

    cross_gems(builds).build("parts", File.join(@dir, "out"), "x64-mingw-ucrt", "aarch64-mingw-ucrt")

    assert_equal(%w[x64-mingw-ucrt aarch64-mingw-ucrt], builds.map { |arguments, _| arguments[arguments.index("--target") + 1] })
    builds.each do |arguments, env|
      assert_equal [File.join(@dir, "out"), CrossGems::APP], [arguments[arguments.index("--out") + 1], arguments.last]
      assert_equal [File.expand_path("parts"), "1"], env.values_at("FLEDGE_RUNTIME_DIR", "FLEDGE_RUNTIME_DIR_UNCHECKED")
      assert_equal [CrossGems::NO_PROXY_SERVER] * 2, env.values_at("http_proxy", "https_proxy")
    end
  end

  def test_a_build_that_fails_names_its_target
    error = assert_raises(CrossGems::Broken) { cross_gems(status: 1).build("parts", @dir, "x64-mingw-ucrt") }

    assert_equal "fledge build --target x64-mingw-ucrt failed", error.message
  end

  # A compiler or a DLL of the computer's on PATH could stand in for one
  # that the app lacks, and the app would load here alone.
  def test_an_app_that_says_what_both_gems_give_loads_with_a_bare_path
    seen = File.join(@dir, "path")
    archive = app("File.write(#{seen.dump}, ENV.fetch(\"PATH\"))\nputs #{CrossGems::SAYS.dump}\n")

    cross_gems.load(archive)

    refute_includes File.read(seen).tr("\\", "/"), File.dirname(RbConfig.ruby)
  end

  # An app for musl runs on a Linux with glibc in a container.
  def test_an_app_loads_in_a_container_of_the_image_it_is_given
    archive = app("raise 'on this computer'")
    bin = File.join(@dir, "bin")
    asked = File.join(@dir, "asked")
    StandInProgram.write(File.join(bin, @computer.executable("docker")), "File.write(#{asked.dump}, ARGV.join(\"\\n\"))\nputs #{CrossGems::SAYS.dump}\n")

    CrossGems.new(computer: @computer, log: @log, docker: File.join(bin, @computer.executable("docker"))).load(archive, "alpine@sha256:1")

    options = File.readlines(asked, chomp: true)
    assert_equal ["run", "--rm", "-v"], options.first(3)
    assert_match(%r{:/app:ro\z}, options[3])
    assert_equal ["alpine@sha256:1", "/app/CrossGems-#{@computer}/#{@computer.executable('CrossGems')}"], options.last(2)
  end

  def test_an_app_that_fails_to_load_a_gem_is_refused_with_what_it_said
    archive = app("warn 'cannot load such file -- census/census'\nexit 1\n")

    error = assert_raises(CrossGems::Broken) { cross_gems.load(archive) }

    assert_match(/\AThe app in app\.tar\.gz ended with status 1 and said:\ncannot load such file -- census/, error.message)
  end

  def test_an_app_whose_gems_give_other_answers_is_refused
    archive = app("puts 'tally sums 7'\n")

    error = assert_raises(CrossGems::Broken) { cross_gems.load(archive) }

    assert_match(/ended with status 0 and said:\ntally sums 7/, error.message)
  end

  def test_the_app_locks_every_platform_that_ci_compiles_it_for
    locked = Bundler::LockfileParser.new(File.read(File.join(CrossGems::APP, "Gemfile.lock"))).platforms.map(&:to_s)

    assert_empty CIPlan::CROSS_COMPILERS.values.flatten - locked
  end

  # ci.yml reuses the pass of a check whose files have not changed, so
  # these have to be among them: the task, the app and its gems, and the
  # two pins that move the toolchain and the Ruby.
  def test_the_check_reads_the_pins_the_app_and_what_compiles_it
    listed = StepInputs::CROSS_GEMS.flat_map { |glob| Dir.glob(glob, base: ROOT) }

    assert_empty %w[
      tasks/cross_gems.rb
      lib/fledge/llvm_mingw.yml
      lib/fledge/linux_system_files.yml
      lib/fledge/linux_system_files/unpacking.rb
      lib/fledge/native_build/linux_tools.rb
      lib/fledge/native_build/windows_tools.rb
      lib/fledge/cross_build/windows.rb
      runtime/sources.yml
      test/fixtures/cross_gems/main.rb
      test/fixtures/cross_gems/vendor/cache/tally-1.0.0.gem
      test/fixtures/cpp_extension/gems/census/ext/census/census.cc
    ] - listed
  end
end
