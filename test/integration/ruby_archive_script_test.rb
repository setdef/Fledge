# frozen_string_literal: true

# Tests how .github/scripts/ruby-archive.sh starts its container. Each
# test runs the script with bash, with a container program on PATH that
# keeps the arguments it is given and exits, so that the build itself,
# which needs a computer of the platform's architecture and an hour,
# does not run.

require_relative "../test_helper"
require "bundler"
require "open3"
require "yaml"
require "tmpdir"

class RubyArchiveScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "ruby-archive.sh")

  def setup
    skip "the workflow's script runs on Linux, with bash" if Gem.win_platform?
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(@bin)
    @log = File.join(@dir, "arguments")
    %w[docker podman].each do |program|
      File.write(File.join(@bin, program), "#!/bin/sh\necho \"#{program} $*\" >> \"$FAKE_CONTAINER_LOG\"\n")
      File.chmod(0o755, File.join(@bin, program))
    end
    fake_package_downloads
  end

  # The package files the script would download before the image starts,
  # as .github/scripts/deb-packages.rb lists them, without the
  # network: a ruby on PATH that answers for that script and runs the
  # real Ruby for anything else.
  PACKAGES = ["#{'a' * 64}/make_4.3-4.1build1_amd64.deb", "#{'b' * 64}/libc6_2.35-0ubuntu3.19_amd64.deb"].freeze

  def fake_package_downloads
    File.write(File.join(@bin, "ruby"), <<~SH)
      #!/bin/sh
      case "$1" in
        */deb-packages.rb) [ "$2" = ubuntu-jammy-packages ] && [ "$3" = "#{platform}" ] && printf '%s\\n' #{PACKAGES.join(' ')} ;;
        *) exec "#{RbConfig.ruby}" "$@" ;;
      esac
    SH
    File.chmod(0o755, File.join(@bin, "ruby"))
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # The platform of this computer's architecture, which the script
  # builds on and refuses to emulate.
  def platform
    %w[arm64 aarch64].include?(RbConfig::CONFIG["host_cpu"]) ? "aarch64-linux" : "x86_64-linux"
  end

  def build(**environment)
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "FAKE_CONTAINER_LOG" => @log, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
    # The script runs the runner's own Ruby, which under this suite's
    # bundle exec would load json before Bundler's setup does.
    out, status = Bundler.with_unbundled_env { Open3.capture2e(env.merge(environment), "bash", SCRIPT, platform) }
    assert status.success?, out
    File.read(@log)
  end

  def test_docker_runs_the_build_and_hands_back_what_it_wrote
    ran = build

    assert_match(/\Adocker run --rm /, ran)
    assert_includes ran, "-e FLEDGE_OWNER=#{Process.uid}:#{Process.gid}"
  end

  # Podman has no daemon and runs as the account, so its container's root
  # is the account: what the build writes in the checkout is the
  # account's already, and a chown to the account's ID, which inside
  # a user namespace is another user's, would take it away.
  def test_podman_runs_the_build_and_leaves_the_ownership_of_what_it_wrote
    ran = build("FLEDGE_CONTAINER" => "podman")

    assert_match(/\Apodman run --rm /, ran)
    refute_includes ran, "FLEDGE_OWNER"
  end

  # The image has no curl to download the package files with, so they
  # are downloaded before it starts and handed to it by their place in
  # the download cache, which it mounts.
  def test_the_image_installs_the_package_files_downloaded_before_it_starts
    ran = build

    assert_includes ran, "/fledge/downloads:/cache/fledge/downloads "
    assert ran.chomp.end_with?(" .github/scripts/ruby-archive.sh --in-image #{platform} #{PACKAGES.join(' ')}"), ran
  end

  # Podman resolves a name with no registry through a list of
  # registries, and refuses when it cannot ask which one to use.
  def test_the_image_names_its_registry
    assert_includes build, " docker.io/library/ubuntu:22.04@sha256:"
  end

  # The pin move changes runtime/sources.yml and nothing else, so the
  # build runs the image that file pins.
  def test_the_image_is_the_one_sources_yml_pins
    pinned = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).dig("images", "ubuntu-jammy", "image")

    assert_includes build, " docker.io/library/#{pinned} "
  end
end
