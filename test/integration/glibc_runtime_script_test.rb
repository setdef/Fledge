# frozen_string_literal: true

# Tests how .github/scripts/glibc-runtime.sh chooses the program that runs
# its images. Each test runs the script with bash, on a PATH of symlinks to
# the few real programs it uses and fakes of the others, which keep the
# arguments they are given and exit, so that the build itself, which needs
# a computer of the platform's architecture and an hour, does not run, and
# so that a docker or podman on the computer running the suite does not
# answer.

require_relative "../test_helper"
require "bundler"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class GlibcRuntimeScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "glibc-runtime.sh")
  REAL_PROGRAMS = %w[bash sh env dirname uname mkdir rm sed git mktemp chmod id cat].freeze

  def setup
    skip "the workflow's script runs on Linux, with bash" if Gem.win_platform?
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(@bin)
    @log = File.join(@dir, "arguments")
    REAL_PROGRAMS.each { |program| File.symlink(real(program), File.join(@bin, program)) }
    fake_downloads
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def real(program)
    ENV.fetch("PATH").split(File::PATH_SEPARATOR).filter_map do |folder|
      path = File.join(folder, program)
      path if File.executable?(path) && !File.directory?(path)
    end.first or flunk("no #{program} on PATH")
  end

  def fake(program, body)
    File.write(File.join(@bin, program), "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, File.join(@bin, program))
  end

  # A program that logs how it was run, answers --version and info with
  # what its kind would, and exits.
  def container_program(program, version:, rootless: "false")
    fake(program, <<~SH)
      case "$1" in
        --version) echo '#{version}' ;;
        info) echo '#{rootless}' ;;
        *) echo "#{program} $*" >> "$FAKE_LOG" ;;
      esac
    SH
  end

  # The downloads the script would make before the image starts, without
  # the network: a ruby that answers for fetch_pin.rb with a file in the
  # download cache and runs the real Ruby for anything else.
  def fake_downloads
    fake("ruby", <<~SH)
      case "$1" in
        */fetch_pin.rb) echo "$XDG_CACHE_HOME/fledge/downloads/$2" ;;
        *) exec "#{RbConfig.ruby}" "$@" ;;
      esac
    SH
  end

  # Enough of crane, tar, and bwrap for the build that enters the image
  # without a container program, in place of the real ones, which would
  # download and unpack an image.
  def fake_unprivileged_tools
    fake("crane", <<~SH)
      case "$1" in
        config) echo '{"config":{"Env":["PATH=/usr/bin"]}}' ;;
      esac
    SH
    fake("tar", "cat > /dev/null")
    fake("bwrap", 'echo "bwrap $*" >> "$FAKE_LOG"')
  end

  # The platform of this computer's architecture, which the script
  # builds on and refuses to emulate.
  def platform
    %w[arm64 aarch64].include?(RbConfig::CONFIG["host_cpu"]) ? "aarch64-linux" : "x86_64-linux"
  end

  def run_script
    env = { "PATH" => @bin, "FAKE_LOG" => @log, "XDG_CACHE_HOME" => File.join(@dir, "cache"), "TMPDIR" => @dir }
    # The script runs the runner's Ruby, which under this suite's
    # bundle exec would load json before Bundler's setup does.
    Bundler.with_unbundled_env { Open3.capture2e(env, real("bash"), SCRIPT, platform) }
  end

  # Every command the script ran, as the fakes logged it. The Alpine
  # image's command holds a line break, so a command starts at the name
  # of its program.
  def build
    out, status = run_script
    assert status.success?, out
    File.read(@log).split(/\n(?=(?:docker|podman|bwrap) )/).map(&:chomp)
  end

  def test_docker_runs_both_images_and_hands_back_what_they_wrote
    container_program("docker", version: "Docker version 27.3.1, build ce12230")
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    ran = build

    assert_equal 2, ran.size
    ran.each do |command|
      assert_match(/\Adocker run --rm /, command)
      assert_includes command, " -e FLEDGE_OWNER=#{Process.uid}:#{Process.gid} "
    end
  end

  # Podman's root is the account that runs it, so what the build writes in
  # the checkout is the account's already, and a chown to the account's ID,
  # which inside a user namespace is another user's, would take it away.
  def test_rootless_podman_runs_both_images_and_leaves_the_ownership_of_what_they_wrote
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    ran = build

    assert_equal 2, ran.size
    ran.each do |command|
      assert_match(/\Apodman run --rm /, command)
      refute_includes command, "FLEDGE_OWNER"
    end
  end

  # Podman resolves a name with no registry through a list of registries,
  # and stops when none is defined, so each image has its registry. The
  # image is the one runtime/sources.yml pins, since the pin move changes
  # that file and nothing else.
  def test_each_image_has_its_registry_and_is_the_one_sources_yml_pins
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    sources = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"))
    alpine, manylinux = build

    assert_includes alpine, " docker.io/library/#{sources.dig('images', 'alpine-ruby', 'image')} "
    assert_includes manylinux, " #{sources.dig('manylinux', 'images', platform)} "
  end

  # podman-docker installs podman's program under docker's name.
  def test_a_docker_command_that_is_rootless_podman_leaves_the_ownership_too
    container_program("docker", version: "podman version 5.7.0", rootless: "true")
    ran = build

    assert_equal 2, ran.size
    ran.each do |command|
      assert_match(/\Adocker run --rm /, command)
      refute_includes command, "FLEDGE_OWNER"
    end
  end

  # A rootful podman's root is the computer's root, as Docker's is.
  def test_rootful_podman_hands_back_what_it_wrote
    container_program("podman", version: "podman version 5.7.0", rootless: "false")

    assert(build.all? { |command| command.include?(" -e FLEDGE_OWNER=#{Process.uid}:#{Process.gid} ") })
  end

  # With no container program, bubblewrap enters each image, and nothing
  # hands back an owner, since its root is the account.
  def test_with_no_container_program_bubblewrap_enters_both_images
    fake_unprivileged_tools
    ran = build

    assert_equal 2, ran.size
    ran.each do |command|
      assert_match(/\Abwrap --unshare-user --uid 0 /, command)
      refute_includes command, "FLEDGE_OWNER"
    end
  end

  def test_with_nothing_to_run_the_images_the_script_says_so
    fake_unprivileged_tools
    FileUtils.rm(File.join(@bin, "bwrap"))
    out, status = run_script

    refute status.success?
    assert_includes out, "no docker or podman, and no bwrap"
  end
end
