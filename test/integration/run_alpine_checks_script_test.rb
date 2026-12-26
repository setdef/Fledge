# frozen_string_literal: true

# Tests how .github/scripts/run-alpine-checks.sh starts the container that
# runs alpine-checks.sh. Each test runs the script with bash, on a PATH of
# symlinks to the few real programs it uses and fakes of docker and podman,
# which keep their arguments and exit, so that the checks, which need an
# image and minutes, do not run, and so that a docker or podman on the
# computer running the suite does not answer.

require_relative "../test_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class RunAlpineChecksScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  REAL_PROGRAMS = %w[bash sh env dirname mkdir id cat git].freeze

  def setup
    skip "the workflow's script runs on Linux, with bash" if Gem.win_platform?
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(@bin)
    @log = File.join(@dir, "arguments")
    REAL_PROGRAMS.each { |program| File.symlink(real(program), File.join(@bin, program)) }
    fake("ruby", %(exec "#{RbConfig.ruby}" "$@"))
    @checkout = checkout_in("checkout", worktree: false)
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

  # Runs the script with +env+ and nothing else of this process's
  # environment, since a job of CI sets GITHUB_STEP_SUMMARY for every step,
  # this suite's included, and the script mounts the file it names. Returns
  # the script's status.
  def run_script(platform: "x86_64-linux-musl", runtimes: File.join(@dir, "runtimes"), checkout: @checkout, **env)
    env = { "PATH" => @bin, "FAKE_LOG" => @log, "HOME" => @dir, "XDG_CACHE_HOME" => File.join(@dir, "cache") }.merge(env)
    script = File.join(checkout, ".github", "scripts", "run-alpine-checks.sh")
    out, status = Open3.capture2e(env, real("bash"), script, platform, runtimes, unsetenv_others: true)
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
      "#{@checkout}:/fledge",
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
    run_script("UNIT" => "true", "OPT_IN" => "true", "RUBY_SPEC" => "false")

    assert_equal %w[XDG_CACHE_HOME=/cache UNIT INTEGRATION RUBY_SPEC OPT_IN BUNDLE_FROZEN], values_of("-e").first(6)
  end

  # ruby/spec's reports and Fledge's app go to folders the step gives, the
  # job's summary to /summary, and the step's outputs, which say what passed,
  # to /output, when the step gives them.
  def test_folders_the_step_names_are_mounted_and_named_to_the_container
    docker
    reports = File.join(@dir, "reports")
    app = File.join(@dir, "app")
    run_script("RUBY_SPEC_DIR" => reports, "FLEDGE_APP_DIR" => app, "GITHUB_STEP_SUMMARY" => File.join(@dir, "summary"), "GITHUB_OUTPUT" => File.join(@dir, "output"))

    assert_includes values_of("-v"), "#{reports}:/ruby-spec"
    assert_includes values_of("-v"), "#{app}:/fledge-app"
    assert_includes values_of("-v"), "#{@dir}/summary:/summary"
    assert_includes values_of("-e"), "RUBY_SPEC_OUT=/ruby-spec"
    assert_includes values_of("-e"), "FLEDGE_APP_OUT=/fledge-app"
    assert_includes values_of("-e"), "GITHUB_STEP_SUMMARY=/summary"
    assert_includes values_of("-v"), "#{@dir}/output:/output"
    assert_includes values_of("-e"), "GITHUB_OUTPUT=/output"
    assert_path_exists reports
    assert_path_exists app
  end

  def test_folders_the_step_leaves_out_are_not_mounted
    docker
    run_script("FLEDGE_APP_DIR" => "")

    assert_equal 3, values_of("-v").size
    assert_equal %w[XDG_CACHE_HOME=/cache UNIT INTEGRATION RUBY_SPEC OPT_IN BUNDLE_FROZEN], values_of("-e").first(6)
  end

  # The unit tests read no runtime, and a bundle that outlives the
  # container is one CI can cache.
  def test_no_runtimes_are_mounted_for_the_unit_tests_alone_and_the_bundle_is_where_the_step_keeps_it
    docker
    bundle = File.join(@dir, "bundle")
    env = { "UNIT" => "true", "ALPINE_BUNDLE" => bundle }
    run_script(runtimes: "", **env)

    refute(values_of("-v").any? { |mount| mount.end_with?(":/runtimes") })
    assert_includes values_of("-v"), "#{bundle}:/bundle"
    assert_includes values_of("-e"), "BUNDLE_PATH=/bundle"
    assert_path_exists bundle
  end

  def test_a_computer_with_neither_docker_nor_podman_fails_saying_so
    status = run_script

    refute_predicate status, :success?
    assert_includes @output, "neither docker nor podman is a command here"
  end

  # CI's step has no XDG_CACHE_HOME, so its downloads are in the cache
  # folder under the account's home, where Fledge's builds keep them.
  def test_downloads_are_in_the_cache_folder_of_the_home_when_the_computer_names_none
    docker
    status = run_script("XDG_CACHE_HOME" => nil)

    assert_predicate status, :success?, @output
    assert_includes values_of("-v"), "#{@dir}/.cache/fledge/downloads:/cache/fledge/downloads"
    assert_path_exists File.join(@dir, ".cache", "fledge", "downloads")
  end

  def test_docker_is_chosen_before_podman_when_a_computer_has_both
    docker
    fake("podman", %(echo podman > "$FAKE_LOG.podman"))
    status = run_script

    assert_predicate status, :success?, @output
    assert_equal "run", arguments.first
    refute_path_exists "#{@log}.podman"
  end

  # Only a program that says it is podman is asked whether it is rootless.
  def test_docker_gives_the_container_the_owner_whatever_it_answers_about_rootless_podman
    container_program("docker", version: "Docker version 28.0.0", rootless: "true")
    run_script

    assert_includes values_of("-e"), "FLEDGE_OWNER=#{Process.uid}:#{Process.gid}"
  end

  # A checkout the script runs from: the script and the pins it reads, with
  # a .git folder as a clone has, or, with +worktree+, a worktree of a
  # repository.
  def checkout_in(name, worktree:)
    checkout = File.join(@dir, name)
    if worktree
      main = File.join(@dir, "main-#{name}")
      system("git", "init", "-q", "-b", "trunk", main, exception: true)
      system("git", "-C", main, "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "x", exception: true)
      system("git", "-C", main, "worktree", "add", "-q", "--detach", checkout, exception: true)
    else
      FileUtils.mkdir_p(File.join(checkout, ".git"))
    end
    FileUtils.mkdir_p([File.join(checkout, "runtime"), File.join(checkout, ".github", "scripts")])
    FileUtils.cp(File.join(ROOT, "runtime", "sources.yml"), File.join(checkout, "runtime"))
    %w[run-alpine-checks.sh git-mounts.sh].each do |script|
      FileUtils.cp(File.join(ROOT, ".github", "scripts", script), File.join(checkout, ".github", "scripts"))
    end
    checkout
  end

  # In a worktree, .git is a file whose path git in the container reads as
  # written, so the repository's git directory is mounted at that path.
  def test_a_worktrees_git_directory_is_mounted_where_its_git_file_points
    docker
    checkout = checkout_in("worktree", worktree: true)
    status = run_script(checkout:)
    pointed = File.read(File.join(checkout, ".git"))[/^gitdir: (.*)$/, 1]
    mounted = values_of("-v").map { |mount| mount.split(":") }.select { |from, to| from == to }.map(&:first)

    assert_predicate status, :success?, @output
    assert_equal 1, mounted.size
    assert pointed.start_with?("#{mounted.first}/"), "#{pointed} is not in #{mounted.first}"
    assert_includes values_of("-v"), "#{checkout}:/fledge"
  end

  def test_a_checkout_with_its_git_directory_in_it_mounts_nothing_more
    docker
    status = run_script

    assert_predicate status, :success?, @output
    assert_equal 3, values_of("-v").size
  end

  # A repository that borrows objects (clone --shared) holds its history in
  # the folders its alternates file lists,
  # one a path from the object folder, and git in the container fails
  # without them: each is mounted read-only at its own path, and so is
  # each that those borrow from.
  def test_object_folders_a_repository_borrows_from_are_mounted_read_only_at_their_own_paths
    docker
    absolute = File.join(@dir, "elsewhere", "objects")
    chained = File.join(@dir, "chained", "objects")
    FileUtils.mkdir_p([File.join(@checkout, ".git", "objects", "info"), File.join(absolute, "info"), chained])
    File.write(File.join(@checkout, ".git", "objects", "info", "alternates"), "# borrowed\n#{absolute}\n../../../chained/objects\n")
    File.write(File.join(absolute, "info", "alternates"), "#{chained}\n")
    status = run_script

    assert_predicate status, :success?, @output
    assert_equal ["#{absolute}:#{absolute}:ro", "#{chained}:#{chained}:ro", "#{chained}:#{chained}:ro"].sort, values_of("-v").grep(/:ro\z/).sort
  end

  def test_a_repository_that_borrows_nothing_mounts_no_object_folder
    docker
    run_script

    assert_empty values_of("-v").grep(/:ro\z/)
  end
end
