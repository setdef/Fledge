# frozen_string_literal: true

# Tests how .github/scripts/linux-runtime.sh chooses the program that runs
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
require_relative "../../tasks/runtime_builder"

class LinuxRuntimeScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  REAL_ENTRIES = Dir.children(ROOT) - %w[tmp]
  REAL_PROGRAMS = %w[bash sh env dirname uname mkdir rm sed git mktemp chmod id cat].freeze

  def setup
    skip "the workflow's script runs on Linux, with bash" if Gem.win_platform?
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(@bin)
    @log = File.join(@dir, "arguments")
    REAL_PROGRAMS.each { |program| File.symlink(real(program), File.join(@bin, program)) }
    fake_downloads
    make_checkout
  end

  # A checkout of links to this one's files and a tmp folder of its own, so
  # that a program the computer built in tmp/appimage-runtime is neither
  # read nor removed.
  def make_checkout
    @checkout = File.join(@dir, "checkout")
    FileUtils.mkdir_p(File.join(@checkout, "tmp"))
    REAL_ENTRIES.each { |entry| File.symlink(File.join(ROOT, entry), File.join(@checkout, entry)) }
  end

  def script = File.join(@checkout, ".github", "scripts", "linux-runtime.sh")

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

  def run_script(*kind, building: platform)
    env = { "PATH" => @bin, "FAKE_LOG" => @log, "XDG_CACHE_HOME" => File.join(@dir, "cache"), "TMPDIR" => @dir }
    # The script runs the runner's Ruby, which under this suite's
    # bundle exec would load json before Bundler's setup does.
    Bundler.with_unbundled_env { Open3.capture2e(env, real("bash"), script, building, *kind) }
  end

  # Every command the script ran, as the fakes logged it. The Alpine
  # image's command holds a line break, so a command starts at the name
  # of its program.
  def build(*kind, building: platform)
    out, status = run_script(*kind, building:)
    @output = out
    assert status.success?, out
    File.read(@log).split(/\n(?=(?:docker|podman|bwrap) )/).map(&:chomp)
  end

  # The image runtime/sources.yml pins for this computer's default or
  # opt-in runtime.
  def manylinux(opt_in: false)
    RuntimeBuilder.new(platform: Fledge::Platform.find(platform), opt_in:).glibc_image
  end

  # The program the Alpine image builds, which the script leaves where
  # the build in the manylinux image finds it.
  def appimage_runtime
    File.join(@checkout, "tmp", "appimage-runtime", "runtime-#{platform.split('-').first}")
  end

  # Leaves a program in tmp/appimage-runtime as a build of this checkout
  # does, with a record of the inputs it would be built from now.
  def leave_appimage_runtime
    FileUtils.mkdir_p(File.dirname(appimage_runtime))
    File.binwrite(appimage_runtime, "built")
    builder = RuntimeBuilder.appimage_runtime_builder(platform)
    recipe = RuntimeBuilder::AppImageRuntime.new(builder:, build_dir: @dir)
    record = JSON.parse(recipe.key.to_json).merge("sha256" => Digest::SHA256.file(appimage_runtime).hexdigest)
    File.write(recipe.record_path(appimage_runtime), JSON.generate(record))
    recipe
  end

  # AppImage's runtime is in an opt-in runtime alone, so a default
  # runtime's build runs the manylinux image only, and leaves no program in
  # tmp/appimage-runtime.
  def test_a_default_runtime_starts_no_alpine_container
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    ran = build

    assert_equal 1, ran.size
    assert_includes ran.first, " #{manylinux} "
    assert_includes ran.first, " --in-image #{platform} default "
    refute_path_exists appimage_runtime
  end

  # The Fledge app's gems compile where it is built, so it is built where
  # its runtime is, and needs no newer glibc than that does.
  def test_the_fledge_app_is_built_in_the_image_of_the_default_runtime
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(runtimes)
    out = File.join(@dir, "out")
    ran = build("app", runtimes, out)

    assert_equal 1, ran.size
    assert ran.first.end_with?(" #{manylinux} .github/scripts/glibc-app.sh /cache/fledge/downloads/mise"), ran.first
    assert_includes ran.first, " -v #{runtimes}:/runtimes -v #{out}:/fledge-app "
    refute_includes ran.first, "FLEDGE_OWNER"
  end

  def test_the_fledge_app_needs_a_program_that_runs_images
    FileUtils.mkdir_p(File.join(@dir, "runtimes"))
    out, status = run_script("app", File.join(@dir, "runtimes"), File.join(@dir, "out"))

    assert_equal 1, status.exitstatus, out
    assert_includes out, "no docker or podman to build the app in #{manylinux}"
  end

  # run-alpine-checks.sh builds the app of a musl platform.
  def test_the_fledge_app_of_a_musl_platform_is_refused
    out, status = run_script("app", @dir, @dir, building: "#{platform}-musl")

    assert_equal 2, status.exitstatus, out
  end

  # A musl runtime builds in Alpine, whose Ruby runs the builder, with no
  # manylinux image and no Ruby downloaded for one.
  def test_a_musl_runtime_builds_in_alpine_with_the_packages_for_a_runtime
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    ran = build(building: "#{platform}-musl")
    alpine = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).dig("images", "alpine-ruby", "image")

    assert_equal 1, ran.size
    assert_includes ran.first, "docker.io/library/#{alpine} "
    assert_includes ran.first, ".github/scripts/alpine-packages.sh runtime && ruby tasks/runtime_builder.rb #{platform}-musl"
    refute_includes ran.first, "manylinux"
    refute_path_exists appimage_runtime
  end

  # A musl runtime built from what it would be built from now is reused
  # before Alpine starts, so the reuse installs no package, whatever
  # compiler Alpine's packages gave the build.
  def test_a_musl_runtime_built_from_the_checkouts_files_starts_no_alpine_container
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    musl = Fledge::Platform.find("#{platform}-musl")
    builder = RuntimeBuilder.new(platform: musl, host: musl, work: File.join(@checkout, "tmp", "runtime"))
    FileUtils.mkdir_p(File.dirname(builder.archive_path))
    [builder.archive_path, *builder.published.values.map { |name| File.join(File.dirname(builder.archive_path), name) }].each { |file| File.write(file, "x") }
    record = JSON.parse(builder.key.to_json).tap { |key| key.fetch("parts")["toolchain"] = "0" }
    File.write(builder.key_path, JSON.generate(record))
    out, status = run_script(building: musl.name)

    assert status.success?, out
    assert_includes out, "#{musl.name}: reusing #{builder.archive_path}"
    refute_path_exists @log
  end

  # The opt-in musl runtime takes the AppImage runtime that a glibc build
  # of the same checkout left, as an opt-in glibc runtime does.
  def test_an_opt_in_musl_runtime_takes_the_appimage_runtime_another_build_left
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    leave_appimage_runtime
    ran = build("optin", building: "#{platform}-musl")

    assert_equal 1, ran.size
    assert_includes ran.first, "ruby tasks/runtime_builder.rb #{platform}-musl optin"
    assert_includes ran.first, " -e FLEDGE_APPIMAGE_RUNTIME "
    assert_includes @output, "reusing #{appimage_runtime}"
  end

  def test_a_program_built_from_what_it_would_be_built_from_now_starts_no_alpine_container
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    leave_appimage_runtime
    ran = build("optin")

    assert_equal 1, ran.size
    assert_includes ran.first, " #{manylinux(opt_in: true)} "
    assert_includes @output, "reusing #{appimage_runtime}"
    assert_path_exists appimage_runtime
  end

  def test_a_program_built_from_other_inputs_is_removed_and_built_again
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    recipe = leave_appimage_runtime
    record = JSON.parse(File.read(recipe.record_path(appimage_runtime))).tap { |parts| parts.fetch("parts")["Alpine packages"] = "0" }
    File.write(recipe.record_path(appimage_runtime), JSON.generate(record))
    ran = build("optin")

    assert_equal 2, ran.size
    assert_includes @output, "building, because its Alpine packages changed since it was built"
    refute_path_exists appimage_runtime
    refute_path_exists recipe.record_path(appimage_runtime)
  end

  def test_docker_runs_both_images_and_hands_back_what_they_wrote
    container_program("docker", version: "Docker version 27.3.1, build ce12230")
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    ran = build("optin")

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
    ran = build("optin")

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
    alpine, glibc = build("optin")

    assert_includes alpine, " docker.io/library/#{sources.dig('images', 'alpine-ruby', 'image')} "
    assert_includes glibc, " #{manylinux(opt_in: true)} "
    assert_includes glibc, " --in-image #{platform} optin "
  end

  # The opt-in runtime has a floor of its own, so its image is asked for
  # by the runtime's kind and not by the platform alone.
  def test_the_opt_in_runtimes_image_is_the_one_of_its_floor
    container_program("podman", version: "podman version 5.7.0", rootless: "true")
    leave_appimage_runtime
    glibc, = build("optin")

    assert_includes glibc, " #{manylinux(opt_in: true)} "
    assert_includes glibc, " --in-image #{platform} optin "
  end

  # podman-docker installs podman's program under docker's name.
  def test_a_docker_command_that_is_rootless_podman_leaves_the_ownership_too
    container_program("docker", version: "podman version 5.7.0", rootless: "true")
    ran = build("optin")

    assert_equal 2, ran.size
    ran.each do |command|
      assert_match(/\Adocker run --rm /, command)
      refute_includes command, "FLEDGE_OWNER"
    end
  end

  # A rootful podman's root is the computer's root, as Docker's is.
  def test_rootful_podman_hands_back_what_it_wrote
    container_program("podman", version: "podman version 5.7.0", rootless: "false")

    assert(build("optin").all? { |command| command.include?(" -e FLEDGE_OWNER=#{Process.uid}:#{Process.gid} ") })
  end

  # With no container program, bubblewrap enters each image, and nothing
  # hands back an owner, since its root is the account.
  def test_with_no_container_program_bubblewrap_enters_both_images
    fake_unprivileged_tools
    ran = build("optin")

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
