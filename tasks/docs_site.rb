# frozen_string_literal: true

require "open3"
require "yaml"

# Builds the documentation site with RDoculous (bin/build-site), at the
# release that .config/workflow-pins.yml records for the workflow that
# publishes the site (.github/workflows/docs.yml), so that a build in CI or
# on a contributor's computer is judged by the RDoculous that publishes.
#
# RDoculous has builds for Linux and Windows. mise downloads and runs the one
# for the computer. A Mac runs the Linux build in a container, which has the
# checkout, the repository that a worktree's git reads, and the folder the
# site goes in, each at its path on the Mac.
class DocsSite
  # Ubuntu 24.04 with git and curl, and the glibc 2.39 that RDoculous's build
  # for ARM64 Linux needs.
  IMAGE = "buildpack-deps:noble-scm@sha256:d7b746095ec84f1113d5015af81d200d0cd383fa70b65417fb088f3e70f68377"

  # Downloads the release $0 of RDoculous, checks it against the release's
  # SHA256SUMS, and builds the site of the current folder into $1. The
  # checkout's files belong to another user than the container's, which git
  # refuses unless it is told they are safe.
  SCRIPT = <<~SH
    site=$PWD
    cd /tmp
    release=https://github.com/setdef/RDoculous/releases/download/v$0
    app=rdoculous-$(uname -m)-linux
    echo "Downloading RDoculous $0 from $release" >&2
    curl --fail --silent --show-error --location --max-time 300 --remote-name "$release/$app.tar.gz" --remote-name "$release/SHA256SUMS"
    sha256sum --check --ignore-missing SHA256SUMS
    tar -xzf "$app.tar.gz"
    git config --global --add safe.directory '*'
    cd "$site"
    "/tmp/$app/rdoculous" build --output "$1"
  SH

  # The site of the checkout at +root+, built into +output+ for +platform+, a
  # Ruby platform. +mounts+ answers the volumes that git reads outside the
  # checkout.
  def initialize(root:, output: "tmp/site", platform: RUBY_PLATFORM, mounts: nil)
    @root = root
    @output = File.expand_path(output, root)
    @platform = platform
    @mounts = mounts || method(:git_mounts)
  end

  # The release of RDoculous that publishes the site, such as "0.10.3".
  def release
    YAML.safe_load_file(File.join(@root, ".config/workflow-pins.yml")).fetch("setdef/RDoculous").fetch("tag").delete_prefix("v")
  end

  # The command that builds the site, run in the checkout.
  def command
    @platform.include?("darwin") ? container : mise
  end

  # Builds the site, and answers whether it built.
  def build
    warn "Building the documentation site with RDoculous #{release}, downloaded if this computer lacks it"
    system(*command, chdir: @root)
  end

  private def mise
    [
      "mise",
      "exec",
      "github:setdef/RDoculous[strip_components=1,bin_path=.]@#{release}",
      "--",
      "rdoculous",
      "build",
      "--output",
      @output,
    ]
  end

  private def container
    outside = @output.start_with?("#{@root}/") ? [] : [mount(File.dirname(@output))]
    volumes = [mount(@root), *outside, *@mounts.call]
    [
      "docker",
      "run",
      "--rm",
      *volumes.flat_map { |volume| ["--volume", volume] },
      "--workdir",
      @root,
      IMAGE,
      "sh",
      "-euc",
      SCRIPT,
      release,
      @output,
    ]
  end

  private def mount(folder) = "#{folder}:#{folder}"

  private def git_mounts
    out, status = Open3.capture2(File.join(@root, ".github/scripts/git-mounts.sh"), @root)
    raise "git-mounts.sh failed in #{@root}" unless status.success?

    out.lines(chomp: true)
  end
end
