# frozen_string_literal: true

# Tests how .github/scripts/run-alpine-checks.sh starts the container that
# runs alpine-checks.sh. Each test runs the script with bash, on a PATH of
# symlinks to the few real programs it uses and fakes of docker and podman,
# which keep their arguments and exit, so that the checks, which need an
# image and minutes, do not run, and so that a docker or podman on the
# computer running the suite does not answer.

require_relative "../test_helper"
require "bundler"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class RunAlpineChecksScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  REAL_PROGRAMS = %w[bash sh env dirname mkdir id cat].freeze

  def setup
    skip "the workflow's script runs on Linux, with bash" if Gem.win_platform?
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(@bin)
    @log = File.join(@dir, "arguments")
    REAL_PROGRAMS.each { |program| File.symlink(real(program), File.join(@bin, program)) }
    fake("ruby", %(exec "#{RbConfig.ruby}" "$@"))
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

  # A program that answers --version and info as its kind would, and logs
  # the arguments of a run, one to a line.
  def container_program(program, version:, rootless: "false")
    fake(program, <<~SH)
      case "$1" in
        --version) echo '#{version}' ;;
        info) echo '#{rootless}' ;;
        *) printf '%s\\n' "$@" > "$FAKE_LOG" ;;
      esac
    SH
  end

  def docker = container_program("docker", version: "Docker version 28.0.0")

  def rootless_podman = container_program("podman", version: "podman version 5.7.0", rootless: "true")

  # The arguments the script gave the container program, or flunks with
  # what the script printed.
  def run_script(platform: "x86_64-linux-musl", runtimes: File.join(@dir, "runtimes"), **env)
    env = { "PATH" => @bin, "FAKE_LOG" => @log, "HOME" => @dir, "XDG_CACHE_HOME" => File.join(@dir, "cache") }.merge(env)
    script = File.join(ROOT, ".github", "scripts", "run-alpine-checks.sh")
    out, status = Bundler.with_unbundled_env { Open3.capture2e(env, real("bash"), script, platform, runtimes) }
    @output = out
    status
  end

  def arguments
    File.read(@log).lines.map(&:chomp)
  end

  # The values of each +option+ in +arguments+.
  def values_of(option)
    arguments.each_cons(2).filter_map { |flag, value| value if flag == option }
  end

  def alpine
    "docker.io/library/#{YAML.safe_load_file(File.join(ROOT, 'runtime/sources.yml')).dig('images', 'alpine-ruby', 'image')}"
  end

  # CI's step mounts the checkout, the downloads, and the runtimes, and
  # runs the checks of the platform in the pinned image.
  def test_it_runs_the_checks_of_the_platform_in_the_pinned_image_with_the_checkout_downloads_and_runtimes_mounted
    docker
    status = run_script

    assert_predicate status, :success?, @output
    assert_equal "run", arguments.first
    assert_equal [
      "#{ROOT}:/fledge",
      "#{@dir}/cache/fledge/downloads:/cache/fledge/downloads",
      "#{@dir}/runtimes:/runtimes",
    ], values_of("-v")
    assert_equal ["/fledge"], values_of("-w")
    assert_equal [alpine, ".github/scripts/alpine-checks.sh", "x86_64-linux-musl"], arguments.last(3)
    assert_path_exists File.join(@dir, "cache", "fledge", "downloads")
  end

  # Docker's root is the computer's root, which the container hands back
  # what it wrote to.
  def test_docker_gives_the_container_the_owner_to_hand_back_to
    docker
    run_script

    assert_includes values_of("-e"), "FLEDGE_OWNER=#{Process.uid}:#{Process.gid}"
  end

  # Rootless podman's root is the account, and an owner would take its files
  # away from it.
  def test_rootless_podman_gives_the_container_no_owner
    rootless_podman
    status = run_script

    assert_predicate status, :success?, @output
    refute(values_of("-e").any? { |value| value.start_with?("FLEDGE_OWNER") })
  end

  # A docker command that is podman's, run by an account whose podman is
  # not rootless, hands back as docker does.
  def test_podman_with_root_gives_the_container_the_owner
    container_program("podman", version: "podman version 5.7.0", rootless: "false")
    run_script

    assert_includes values_of("-e"), "FLEDGE_OWNER=#{Process.uid}:#{Process.gid}"
  end

  def test_it_passes_the_variables_of_the_checks_by_name
    docker
    run_script("TESTS" => "true", "OPT_IN" => "true", "RUBY_SPEC" => "false")

    assert_equal %w[XDG_CACHE_HOME=/cache TESTS RUBY_SPEC OPT_IN BUNDLE_FROZEN], values_of("-e").first(5)
  end

  # ruby/spec's reports and Fledge's app go to folders the step gives, and
  # the job's summary to /summary, when the step gives them.
  def test_folders_the_step_names_are_mounted_and_named_to_the_container
    docker
    reports = File.join(@dir, "reports")
    app = File.join(@dir, "app")
    run_script("RUBY_SPEC_DIR" => reports, "FLEDGE_APP_DIR" => app, "GITHUB_STEP_SUMMARY" => File.join(@dir, "summary"))

    assert_includes values_of("-v"), "#{reports}:/ruby-spec"
    assert_includes values_of("-v"), "#{app}:/fledge-app"
    assert_includes values_of("-v"), "#{@dir}/summary:/summary"
    assert_includes values_of("-e"), "RUBY_SPEC_OUT=/ruby-spec"
    assert_includes values_of("-e"), "FLEDGE_APP_OUT=/fledge-app"
    assert_includes values_of("-e"), "GITHUB_STEP_SUMMARY=/summary"
    assert_path_exists reports
    assert_path_exists app
  end

  def test_folders_the_step_leaves_out_are_not_mounted
    docker
    run_script("FLEDGE_APP_DIR" => "")

    assert_equal 3, values_of("-v").size
    assert_equal %w[XDG_CACHE_HOME=/cache TESTS RUBY_SPEC OPT_IN BUNDLE_FROZEN], values_of("-e").first(5)
  end

  def test_a_computer_with_neither_docker_nor_podman_fails_saying_so
    status = run_script

    refute_predicate status, :success?
    assert_includes @output, "neither docker nor podman is a command here"
  end
end
