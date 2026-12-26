# frozen_string_literal: true

# Run as a program, this sets up the bundle before it loads anything, so
# that a plain ruby finds the gems Gemfile takes from git.
if $PROGRAM_NAME == __FILE__
  ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)
  require "bundler/setup"
end

require "fileutils"
require "open3"
require "stringio"
require "tmpdir"
require_relative "download_cache"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/cli"
require_relative "../lib/fledge/linux_system_files"
require_relative "../lib/fledge/llvm_mingw"
require_relative "../lib/fledge/native_build"
require_relative "../lib/fledge/platform"

# An app with a C gem and a C++ gem, which one system compiles for another
# with fledge build --target, and whose own system runs it, for CI to tell
# that the pinned toolchain still compiles gems that load.
#
#   ruby tasks/cross_gems.rb fetch FOLDER TARGET...       downloads the toolchain
#   ruby tasks/cross_gems.rb build FOLDER OUT TARGET...   compiles, with no server
#   ruby tasks/cross_gems.rb load ARCHIVE [IMAGE]         on the app's system
#
# load runs the app in a container of IMAGE when it is given one, as a Linux
# with glibc does for an app that is for musl.
#
# build takes everything from FOLDER, as fledge build takes it from
# FLEDGE_RUNTIME_DIR: the runtimes of this computer and of each target,
# and llvm-mingw and a Linux's system files, which fetch puts there.
class CrossGems
  # test/fixtures/cross_gems, whose main.rb uses both gems.
  APP = File.expand_path("../test/fixtures/cross_gems", __dir__)

  # The name fledge build gives the app's program.
  NAME = "CrossGems"

  # The line main.rb prints when both gems load and answer.
  SAYS = "tally sums 6; census counts be 2, not 1, or 1, to 2, and nil of or"

  # A proxy that nothing listens on, so that a request for a server fails.
  NO_PROXY_SERVER = "http://127.0.0.1:9"

  # A build failed, or an app did not load its gems.
  class Broken < StandardError; end

  # fledge build, run in this process, saying everything to +log+.
  FLEDGE_BUILD = -> (arguments, env:, log:) { Fledge::CLI::Build.new(out: log, err: log, env:).call(arguments) }

  # +computer+ is the Fledge::Platform that runs this, and +fledge_build+
  # answers fledge build's exit status, as FLEDGE_BUILD does. +docker+ is the
  # program that runs a container.
  def initialize(computer: Fledge::Platform.local, log: $stderr, fledge_build: FLEDGE_BUILD, docker: "docker")
    @computer = computer
    @log = log
    @fledge_build = fledge_build
    @docker = docker
  end

  # Puts into +folder+ the llvm-mingw for this computer that +pins+ gives, and
  # the system's files that +system_files+ gives for each of +targets+ that is
  # a Linux, under the names their releases give them, as FLEDGE_RUNTIME_DIR
  # holds them.
  def fetch(folder, *targets, pins: Fledge::LlvmMingw::PINS, system_files: Fledge::LinuxSystemFiles::PINS, cache: DownloadCache.new)
    linuxes = targets.map { |name| Fledge::Platform.find(name) }.select { |platform| platform.os == "linux" }
    FileUtils.mkdir_p(folder)
    [Fledge::LlvmMingw::Pin.of(@computer, pins), *linuxes.flat_map { |platform| Fledge::LinuxSystemFiles::Pin.of(platform, system_files) }].each do |pin|
      FileUtils.cp(cache.fetch(pin.url, pin.sha256), folder)
    end
  end

  # Writes into +out+ the app's archive for each of +targets+, built from
  # +folder+.
  def build(folder, out, *targets)
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => File.expand_path(folder), "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1",
      "http_proxy" => NO_PROXY_SERVER, "https_proxy" => NO_PROXY_SERVER)
    targets.each do |target|
      status = @fledge_build.call(["--target", target, "--out", File.expand_path(out), APP], env:, log: @log)
      raise Broken, "fledge build --target #{target} failed" unless status.zero?
    end
  end

  # Unpacks +archive+ and runs the app, in a container of +image+ when there
  # is one, and the app must load both gems.
  def load(archive, image = nil)
    Dir.mktmpdir do |folder|
      Fledge::Archive.unpack(archive, into: folder)
      program = Dir.glob(File.join("*", @computer.executable(NAME)), base: folder).first or
        raise Broken, "#{File.basename(archive)} holds no #{@computer.executable(NAME)}"
      command = image ? [@docker, "run", "--rm", "-v", "#{folder}:/app:ro", image, "/app/#{program}"] : [File.join(folder, program)]
      said, status = Open3.capture2e(users_environment, *command)
      next if status.success? && said.lines(chomp: true) == [SAYS]

      raise Broken, "The app in #{File.basename(archive)} ended with status #{status.exitstatus} and said:\n#{said}"
    end
  end

  # The environment as a person's who has no Ruby and no compiler: none of
  # the variables Bundler sets for this process, and the system's folders
  # alone on PATH.
  private def users_environment
    ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }.merge("PATH" => system_path)
  end

  # The folders of the system's own programs and DLLs, and no other.
  private def system_path
    return "/usr/bin#{File::PATH_SEPARATOR}/bin" unless @computer.windows?

    File.join(ENV.fetch("SystemRoot"), "System32").tr("/", "\\")
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    case ARGV
    in ["fetch", folder, *targets] then CrossGems.new.fetch(folder, *targets)
    in ["build", folder, out, first, *rest] then CrossGems.new.build(folder, out, first, *rest)
    in ["load", archive] then CrossGems.new.load(archive)
    in ["load", archive, image] then CrossGems.new.load(archive, image)
    else abort "usage: ruby tasks/cross_gems.rb fetch FOLDER TARGET..., build FOLDER OUT TARGET..., or load ARCHIVE [IMAGE]"
    end
  rescue Fledge::Error, CrossGems::Broken => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
