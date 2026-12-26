# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "support/upstream_entries"
require_relative "../tasks/pin_move"

# The move of a pin the watch found behind, on small checkouts written
# here, with upstreams' answers given by each test: the assets and
# digests are what GitHub listed for libffi and llvm-mingw on
# 2026-11-22.
class PinMoveTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  LIBFFI = "https://api.github.com/repos/libffi/libffi/releases?per_page=100"
  LIBFFI_381 = "https://github.com/libffi/libffi/releases/download/v3.8.1/libffi-3.8.1.tar.gz"
  LIBFFI_381_SHA256 = "81e879c094cc5ec3186c48510c6385ac6b3e866192e8bc71a35245703757ee40"
  OLD_SHA256 = "f3a3082a23b37c293a4fcd1053147b371f2ff91fa7ea1b2a52e335676bac82dc"

  SOURCES = <<~YAML
    # The phone runtimes' tools.
    mobile:
      agp: 9.4.1
      gradle:
        version: 9.8.2
        url: https://services.gradle.org/distributions/gradle-9.8.2-bin.zip
        sha256: 21bd5da2de49b642904077f38c0efdc7778e92b3ed0889392dca61b97e389607
        wrapper_sha256: 3b8a25775a69158b5ad2b1d17a80a88dc7b40a352a73eb27d06c612a7ce68e98
    musl-ruby:
      # libffi, for fiddle.
      libffi:
        version: 3.5.2
        url: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
        sha256: #{OLD_SHA256}
      ca-certificates:
        version: cacert-2026-03-19
        url: https://curl.se/ca/cacert-2026-03-19.pem
        sha256: b6e66569cc3d438dd5abe514d0df50005d570bfc96c14dca8f768d020cb96171
    other:
      version: 3.5.2
  YAML

  LICENSES = <<~YAML
    components:
      - id: libffi
        name: libffi, as rv-ruby compiles it
        version: 3.5.2
        evidence: "3.5.2\\0"
        platforms: [x86_64-linux]

      - id: libffi-musl
        name: libffi, as Fledge compiles it
        version: 3.5.2
        download: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
        evidence: "3.5.2\\0"
  YAML

  CHANGELOG = <<~MARKDOWN
    # Changelog

    ## [Unreleased]

    ### Fixed

    - Something.

    ## [0.17.0] - 2026-11-22
  MARKDOWN

  # Serves each URL the body a test gives it, and the SHA-256 of each
  # URL it is asked to download.
  class Answers
    attr_reader :downloaded

    def initialize(bodies, sums = {})
      @bodies = bodies
      @sums = sums
      @downloaded = []
    end

    def call(url) = @bodies.fetch(url)

    def sha256(url)
      @downloaded << url
      @sums.fetch(url)
    end

    def member_sha256(url, member)
      @downloaded << url
      @sums.fetch([url, member])
    end
  end

  def libffi_releases(digest: "sha256:#{LIBFFI_381_SHA256}")
    JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [{ "browser_download_url" => LIBFFI_381, "digest" => digest }] }])
  end

  def entries
    YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched")
  end

  # The outfit pin's entry, for a test of its move, which works the same
  # whether or not a person holds the pin today.
  def outfit_entries
    { "outfit" => entries.fetch("outfit").except("hold") }
  end

  # The files each also in +node+ names, at any depth, a release's among
  # them.
  def also_paths(node)
    return [] unless node.is_a?(Hash)

    (node.fetch("also", {}).keys + node.values.flat_map { |value| also_paths(value) }).uniq
  end

  def checkout(files = {})
    Dir.mktmpdir do |root|
      { "runtime/sources.yml" => SOURCES, "runtime/licenses.yml" => LICENSES, "CHANGELOG.md" => CHANGELOG }.merge(files).each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      yield root
    end
  end

  def finding(name, current, newer) = { "name" => name, "status" => "newer", "current" => current, "newer" => newer }

  # The pins and entries the small checkout has, in place of the
  # repository's.
  SMALL = { "libffi" => { "licenses" => ["libffi-musl"] }, "ca-certificates" => { "pins" => ["musl-ruby.ca-certificates"] } }.freeze

  def mover(root, answers, overrides = {})
    changes = SMALL.merge(overrides)
    PinMove.new(root, UpstreamEntries::ALL.merge(entries).merge(changes) { |_, entry, change| entry.merge(change) }, answers)
  end

  # pin-watch.yml pushes the moves with a token of the release App that
  # may write contents alone, and GitHub refuses such a token a push that
  # changes a workflow. So no move rewrites a file under .github, where
  # the workflows and the actions and scripts they run are.
  def test_no_move_rewrites_a_file_under_github
    rewritten = also_paths(entries)

    assert_includes rewritten, "mise.toml"
    assert_empty rewritten.grep(%r{\A\.github/})
  end

  def test_a_move_rewrites_each_pin_its_licenses_and_the_changelog_from_githubs_digest
    checkout do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))
      move.save
      sources = File.read(File.join(root, "runtime/sources.yml"))

      assert_equal %w[runtime/sources.yml runtime/licenses.yml CHANGELOG.md], changed.keys
      assert_equal 1, sources.scan("version: 3.8.1\n").size
      assert_equal 1, sources.scan("url: #{LIBFFI_381}\n").size
      assert_equal 1, sources.scan("sha256: #{LIBFFI_381_SHA256}\n").size
      assert_includes sources, "  # libffi, for fiddle.\n"
      assert_includes sources, "other:\n  version: 3.5.2\n"
      licenses = File.read(File.join(root, "runtime/licenses.yml"))

      assert_includes licenses, "as rv-ruby compiles it\n    version: 3.5.2\n    evidence: \"3.5.2\\0\""
      assert_includes licenses, "    version: 3.8.1\n    download: #{LIBFFI_381}\n    evidence: \"3.8.1\\0\""
      assert_includes File.read(File.join(root, "CHANGELOG.md")), "## [Unreleased]\n\n### Changed\n\n- libffi 3.8.1, from 3.5.2.\n\n### Fixed\n"
    end
  end

  # A pin of what only CI runs is in a file no runtime's key reads
  # (tasks/pins.rb), so its move writes that file and leaves
  # runtime/sources.yml as it was.
  def test_a_pin_of_ci_moves_in_its_own_file_and_leaves_the_runtimes_pins
    old = "https://github.com/jdx/mise/releases/download/v2026.10.11/mise-v2026.10.11-linux-x64-musl"
    new = "https://github.com/jdx/mise/releases/download/v2026.12.9/mise-v2026.12.9-linux-x64-musl"
    pins = "mise:\n  version: 2026.10.11\n  hosts:\n    x86_64-linux-musl:\n      url: #{old}\n      sha256: #{OLD_SHA256}\n"
    releases = JSON.generate([{ "tag_name" => "v2026.12.9", "assets" => [{ "browser_download_url" => new, "digest" => "sha256:#{LIBFFI_381_SHA256}" }] }])
    checkout(".config/ci-pins.yml" => pins) do |root|
      entry = { "pins" => ["mise"], "github" => "jdx/mise", "tag" => '\Av(?<version>\d{4}\.\d+\.\d+)\z', "ships" => false }
      move = mover(root, Answers.new("https://api.github.com/repos/jdx/mise/releases?per_page=100" => releases), "mise" => entry)
      changed = move.call(finding("mise", "2026.10.11", "2026.12.9"))
      move.save

      assert_equal %w[.config/ci-pins.yml], changed.keys
      assert_equal pins.sub("2026.10.11", "2026.12.9").sub(old, new).sub(OLD_SHA256, LIBFFI_381_SHA256), File.read(File.join(root, ".config/ci-pins.yml"))
      assert_equal SOURCES, File.read(File.join(root, "runtime/sources.yml"))
    end
  end

  def test_a_version_with_a_comment_after_it_moves_and_keeps_the_comment
    sources = SOURCES.sub("version: 3.5.2\n", "version: 3.5.2 # libffi's own tag\n")
    checkout("runtime/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes move.read("runtime/sources.yml"), "  libffi:\n    version: 3.8.1 # libffi's own tag\n"
    end
  end

  LLVM_MINGW_OLD = "https://github.com/mstorsjo/llvm-mingw/releases/download/20261020/llvm-mingw-20261020-ucrt-ubuntu-22.04-x86_64.tar.xz"
  LLVM_MINGW_NEW = "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64.tar.xz"
  LLVM_MINGW_SHA256 = "e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701"

  # Moves llvm-mingw from 20261020 to 20261117 in a checkout whose
  # mise.toml, and the file fledge build reads, pin it too, and yields the
  # move.
  def move_llvm_mingw
    gems = "llvm-mingw-for-gems:\n  version: \"20261020\"\n  hosts:\n    x86_64-linux:\n      url: #{LLVM_MINGW_OLD}\n      sha256: #{'5c' * 32}\n      size: 1\n"
    sources = "llvm-mingw:\n  version: \"20261020\"\n  hosts:\n    x86_64-linux:\n      url: #{LLVM_MINGW_OLD}\n      sha256: #{'5c' * 32}\n"
    mise = "[tools.\"http:llvm-mingw\"]\nversion = \"20261020\"\n" \
      "platforms.linux-x64 = { url = \"#{LLVM_MINGW_OLD}\", checksum = \"sha256:#{'5c' * 32}\" }\n"
    releases = JSON.generate([{ "tag_name" => "20261117", "assets" => [{ "browser_download_url" => LLVM_MINGW_NEW, "digest" => "sha256:#{LLVM_MINGW_SHA256}", "size" => 2 }] }])
    files = { "runtime/sources.yml" => sources, "lib/fledge/llvm_mingw.yml" => gems, "runtime/licenses.yml" => "  - id: compiler-rt\n    version: \"20261020\"\n", "mise.toml" => mise }
    checkout(files) do |root|
      move = mover(root, Answers.new("https://api.github.com/repos/mstorsjo/llvm-mingw/releases?per_page=100" => releases))
      move.call(finding("llvm-mingw", "20261020", "20261117"))
      yield move
    end
  end

  def test_a_quoted_version_keeps_its_quotes
    move_llvm_mingw do |move|
      assert_equal "llvm-mingw:\n  version: \"20261117\"\n  hosts:\n    x86_64-linux:\n      url: #{LLVM_MINGW_NEW}\n" \
        "      sha256: #{LLVM_MINGW_SHA256}\n", move.read("runtime/sources.yml")
    end
  end

  def test_the_llvm_mingw_that_compiles_gems_moves_with_the_launchers
    move_llvm_mingw do |move|
      assert_equal "llvm-mingw-for-gems:\n  version: \"20261117\"\n  hosts:\n    x86_64-linux:\n      url: #{LLVM_MINGW_NEW}\n" \
        "      sha256: #{LLVM_MINGW_SHA256}\n      size: 2\n", move.read("lib/fledge/llvm_mingw.yml")
    end
  end

  def test_a_pin_that_mise_toml_repeats_moves_with_its_url_and_sha256
    move_llvm_mingw do |move|
      assert_equal "[tools.\"http:llvm-mingw\"]\nversion = \"20261117\"\n" \
        "platforms.linux-x64 = { url = \"#{LLVM_MINGW_NEW}\", checksum = \"sha256:#{LLVM_MINGW_SHA256}\" }\n", move.read("mise.toml")
    end
  end

  def test_a_release_with_no_digest_is_downloaded_and_hashed
    checkout do |root|
      answers = Answers.new({ LIBFFI => libffi_releases(digest: nil) }, LIBFFI_381 => "ab" * 32)
      move = mover(root, answers)
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_equal [LIBFFI_381], answers.downloaded.uniq
      assert_equal 1, move.read("runtime/sources.yml").scan("sha256: #{'ab' * 32}\n").size
    end
  end

  # fledge build says how large a program is before it downloads it, so the
  # size moves with the URL, from GitHub's list of the assets.
  def test_a_size_beside_a_url_moves_with_it
    old = "https://github.com/o/tool/releases/download/tool/1.0.0/tool-1.0.0.tar.gz"
    new = old.gsub("1.0.0", "1.1.0")
    pins = "tool:\n  version: 1.0.0\n  hosts:\n    x86_64-linux:\n      url: #{old}\n      sha256: #{'5c' * 32}\n      size: 100\n"
    releases = JSON.generate([{ "tag_name" => "tool/1.1.0", "assets" => [{ "browser_download_url" => new, "digest" => "sha256:#{'ab' * 32}", "size" => 200 }] }])
    checkout("lib/fledge/rcodesign.yml" => pins) do |root|
      entry = { "pins" => ["tool"], "github" => "o/tool", "tag" => '\Atool/(?<version>[\d.]+)\z', "ships" => false }
      move = mover(root, Answers.new("https://api.github.com/repos/o/tool/releases?per_page=100" => releases), "tool" => entry)

      changed = move.call(finding("tool", "1.0.0", "1.1.0"))

      assert_equal pins.gsub("1.0.0", "1.1.0").sub("5c" * 32, "ab" * 32).sub("size: 100", "size: 200"), changed.fetch("lib/fledge/rcodesign.yml")
    end
  end

  def test_a_release_without_the_pinned_asset_moves_nothing
    checkout do |root|
      releases = JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [] }])
      move = mover(root, Answers.new(LIBFFI => releases))
      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_equal "#{LIBFFI} lists no asset #{LIBFFI_381}", error.message
      assert_equal SOURCES, move.read("runtime/sources.yml")
    end
  end

  def test_a_failed_move_leaves_what_an_earlier_one_wrote
    checkout do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases), "zlib" => { "pins" => ["other"], "licenses" => ["zlib"] })
      move.call(finding("libffi", "3.5.2", "3.8.1"))
      after_libffi = move.texts.dup

      assert_raises(PinMove::Error) { move.call(finding("zlib", "3.5.2", "3.6.0")) }
      assert_equal after_libffi, move.texts
    end
  end

  def test_a_pin_named_in_a_pattern_and_a_sha256_beside_its_file
    licenses = "components:\n  - id: ca-certificates\n    version: cacert-2026-03-19\n"
    checkout("runtime/licenses.yml" => licenses) do |root|
      new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
      sha256 = Digest::SHA256.hexdigest("new\n")
      move = mover(root, Answers.new(new_url => "new\n", "#{new_url}.sha256" => "#{sha256}  cacert-2026-11-05.pem\n"))
      move.call(finding("ca-certificates", "2026-03-19", "2026-11-05"))
      sources = move.read("runtime/sources.yml")

      assert_includes sources, "    version: cacert-2026-11-05\n    url: #{new_url}\n    sha256: #{sha256}\n"
      assert_includes move.read("runtime/licenses.yml"), "version: cacert-2026-11-05"
      assert_includes move.read("CHANGELOG.md"), "- Mozilla's CA certificates 2026-11-05, from 2026-03-19.\n"
    end
  end

  def test_gradle_moves_its_wrappers_properties_and_keeps_the_wrapper
    properties = "distributionSha256Sum=21bd5da2de49b642904077f38c0efdc7778e92b3ed0889392dca61b97e389607\n" \
      "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.8.2-bin.zip\n"
    path = "lib/fledge/templates/android/gradle/wrapper/gradle-wrapper.properties"
    page = "docs/reference/platforms.md"
    checkout(path => properties, page => "the project's Gradle wrapper, which downloads Gradle 9.8.2. For a gem's extension\n") do |root|
      new_url = "https://services.gradle.org/distributions/gradle-9.9.2-bin.zip"
      move = mover(root, Answers.new("#{new_url}.sha256" => "ef" * 32))
      move.call(finding("gradle", "9.8.2", "9.9.2"))

      assert_equal "distributionSha256Sum=#{'ef' * 32}\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-9.9.2-bin.zip\n", move.read(path)
      assert_includes move.read("runtime/sources.yml"), "sha256: #{'ef' * 32}\n    wrapper_sha256: 3b8a25775a69158b5ad2b1d17a80a88dc7b40a352a73eb27d06c612a7ce68e98\n"
      assert_equal "the project's Gradle wrapper, which downloads Gradle 9.9.2. For a gem's extension\n", move.read(page)
    end
  end

  def test_a_plain_value_pin_and_a_file_whose_pattern_no_longer_matches
    path = "lib/fledge/mobile_project/android.rb"
    checkout(path => "      AGP = \"9.4.1\"\n") do |root|
      move = mover(root, Answers.new({}))
      move.call(finding("agp", "9.4.1", "9.5.2"))

      assert_includes move.read("runtime/sources.yml"), "  agp: 9.5.2\n"
      assert_equal "      AGP = \"9.5.2\"\n", move.read(path)
    end
    checkout(path => "      AGP = \"9.3.0\"\n") do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({})).call(finding("agp", "9.4.1", "9.5.2")) }

      assert_match(/\A#{path} has nothing .* matches with 9\.4\.1\z/, error.message)
    end
  end

  def test_an_alpine_package_moves_to_the_version_its_branch_serves_and_alone
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n  glib: 2.88.4-r0\n  glib-dev: 2.88.4-r0\n"
    checkout("runtime/sources.yml" => sources, "runtime/upstreams.yml" => File.read(File.join(ROOT, "runtime/upstreams.yml"))) do |root|
      move = PinMove.load(root, Answers.new({}))
      changed = move.call(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0"))

      assert_equal ["runtime/sources.yml"], changed.keys, "no Alpine package ships, so CHANGELOG.md stays"
      assert_equal sources.sub("glib: 2.88.4-r0", "glib: 2.88.5-r0"), move.read("runtime/sources.yml")
      assert_equal "chore: move Alpine's glib to 2.88.5-r0", move.message(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0")).lines.first.chomp
    end
  end

  ALPINE_LICENSES = <<~YAML
    components:
      - id: gcc-runtime-musl
        version: 15.2.0
        evidence: "GCC: (Alpine 15.2.0) 15.2.0"

      - id: gcc-runtime-alpine
        version: 15.2.0
        evidence: "GCC: (Alpine 15.2.0) 15.2.0"
  YAML

  def alpine_checkout(&)
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n"
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => ALPINE_LICENSES, "runtime/upstreams.yml" => File.read(File.join(ROOT, "runtime/upstreams.yml")), &)
  end

  # GCC's libgcc is linked into the musl runtimes' programs and AppImage's
  # runtime, so its move rewrites what the license map says of it, by
  # GCC's own version, and is a change an app's developer reads of.
  def test_an_alpine_package_that_ships_moves_its_licenses_and_the_changelog
    alpine_checkout do |root|
      move = PinMove.load(root, Answers.new({}))
      changed = move.call(finding("alpine-packages.gcc", "15.2.0-r5", "15.3.0-r0"))

      assert_equal %w[CHANGELOG.md runtime/licenses.yml runtime/sources.yml], changed.keys.sort
      assert_equal ALPINE_LICENSES.gsub("15.2.0", "15.3.0"), move.read("runtime/licenses.yml")
      assert_includes move.read("CHANGELOG.md"), "- Alpine's gcc 15.3.0-r0, from 15.2.0-r5.\n"
    end
  end

  RUST_SOURCES = <<~YAML
    rust:
      version: 1.99.1
  YAML

  RUST_FILES = {
    "mise.toml" => "# (channel-rust-1.99.1.toml).\nrust = [\n  { version = \"1.99.1\", profile = \"minimal\", os = [\"linux\", \"macos\"] },\n" \
      "  { version = \"1.99.1-x86_64-pc-windows-gnu\", profile = \"minimal\", os = [\"windows/x64\"] },\n" \
      "  { version = \"1.99.1-aarch64-pc-windows-gnullvm\", profile = \"minimal\", os = [\"windows/arm64\"] },\n]\n",
  }.freeze

  # The Alpine Ruby that runs a musl platform's tests is Docker Hub's
  # build of the Ruby mise.toml pins, so a move of Ruby moves the image's
  # tag and digest with it (issue 402), as a move of any image does.
  def test_a_move_of_ruby_moves_the_alpine_image_of_the_same_ruby
    upstreams = YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml"))
    sources = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml"))
    ruby = sources.dig("ruby", "version")

    assert_includes upstreams.dig("watched", "ruby", "pins"), "images.alpine-ruby"
    assert_equal ruby, sources.dig("images", "alpine-ruby", "version")
    assert_match(/\Aruby:#{Regexp.escape(ruby)}-alpine[\d.]+@sha256:\h{64}\z/, sources.dig("images", "alpine-ruby", "image"))
  end

  # Rust compiles the Rust gems of the examples and fixtures, and no
  # runtime or app carries it, so a move writes no entry in the
  # changelog: mise.toml's Rust and the pin move together, nothing more.
  def test_rust_moves_with_mise_toml_s_rust
    checkout(RUST_FILES.merge("runtime/sources.yml" => RUST_SOURCES)) do |root|
      move = PinMove.new(root, entries, Answers.new({}))
      changed = move.call(finding("rust", "1.99.1", "1.100.1"))

      assert_equal RUST_SOURCES.gsub("1.99.1", "1.100.1"), move.read("runtime/sources.yml")
      RUST_FILES.each { |path, text| assert_equal text.gsub("1.99.1", "1.100.1"), move.read(path), path }
      refute changed.key?("CHANGELOG.md")
    end
  end

  DEBS_SOURCES = <<~YAML
    ubuntu-jammy-packages:
      version: "2026-12-05"
      archives:
        x86_64-linux: https://archive.ubuntu.com/ubuntu
        aarch64-linux: https://ports.ubuntu.com/ubuntu-ports
      kept: https://launchpad.net/ubuntu/+archive/primary/+files
      packages:
        x86_64-linux:
          pool/main/g/glibc/libc6_2.35-0ubuntu3.19_amd64.deb: #{'a1' * 32}
          pool/main/m/make-dfsg/make_4.3-4.1build1_amd64.deb: #{'a2' * 32}
        aarch64-linux:
          pool/main/g/glibc/libc6_2.35-0ubuntu3.19_arm64.deb: #{'a3' * 32}
          pool/main/m/make-dfsg/make_4.3-4.1build1_arm64.deb: #{'a4' * 32}
  YAML

  # Each archive's index of jammy-updates' main names a new build of
  # libc6, and jammy's the build of make the set holds.
  def debs_answers
    index = -> (name, version, path, sha256) { Zlib.gzip("Package: #{name}\nVersion: #{version}\nFilename: #{path}\nSHA256: #{sha256}\n") }
    answers = {}
    { "https://archive.ubuntu.com/ubuntu" => %w[amd64 c1], "https://ports.ubuntu.com/ubuntu-ports" => %w[arm64 c2] }.each do |archive, (arch, sum)|
      answers["#{archive}/dists/jammy-updates/main/binary-#{arch}/Packages.gz"] =
        index.call("libc6", "2.35-0ubuntu3.20", "pool/main/g/glibc/libc6_2.35-0ubuntu3.20_#{arch}.deb", sum * 32)
      answers["#{archive}/dists/jammy/main/binary-#{arch}/Packages.gz"] =
        index.call("make", "4.3-4.1build1", "pool/main/m/make-dfsg/make_4.3-4.1build1_#{arch}.deb", "ff" * 32)
    end
    answers
  end

  # What runtime/upstreams.yml says of the set in the small checkout.
  DEBS = { "pins" => ["ubuntu-jammy-packages"], "suites" => %w[jammy-updates jammy], "components" => ["main"], "ships" => false }.freeze

  # Ubuntu's packages move as one set, each to the file the first suite
  # that has it names, by the SHA-256 its index records; nothing of the
  # set ships, so the changelog is left as it is.
  def test_a_set_of_debian_packages_moves_as_one_to_the_files_the_indexes_name
    answers = Answers.new(debs_answers)
    checkout("runtime/sources.yml" => DEBS_SOURCES) do |root|
      move = mover(root, answers, "ubuntu-jammy-packages" => DEBS)
      changed = move.call(finding("ubuntu-jammy-packages", "2026-12-05", "2026-12-09"))

      expected = DEBS_SOURCES.sub("2026-12-05", "2026-12-09")
        .sub("libc6_2.35-0ubuntu3.19_amd64.deb: #{'a1' * 32}", "libc6_2.35-0ubuntu3.20_amd64.deb: #{'c1' * 32}")
        .sub("libc6_2.35-0ubuntu3.19_arm64.deb: #{'a3' * 32}", "libc6_2.35-0ubuntu3.20_arm64.deb: #{'c2' * 32}")
      assert_equal expected, move.read("runtime/sources.yml")
      assert_equal ["runtime/sources.yml"], changed.keys
      assert_empty answers.downloaded, "each SHA-256 is the one the index records"
    end
  end

  TRIXIE_SOURCES = <<~YAML
    debian-trixie-desktop-tools:
      version: "2026-12-05"
      archives:
        x86_64-linux: https://deb.debian.org/debian
      kept-pool: https://snapshot.debian.org/archive/debian/20261201T000000Z
      packages:
        x86_64-linux:
          pool/main/libx/libxml2/libxml2_2.12.7_amd64.deb: #{'a1' * 32}
    other:
      kept-pool: https://snapshot.debian.org/archive/debian/20261201T000000Z
  YAML

  # A build published after the day a set's snapshot fallback names is not
  # in that snapshot, so a move takes the fallback to the day it moved the
  # set to, as late as that day goes, and leaves another set's alone.
  def test_a_set_of_debian_packages_that_keeps_a_snapshot_moves_the_snapshots_day_with_it
    index = Zlib.gzip("Package: libxml2\nVersion: 2.12.8\nFilename: pool/main/libx/libxml2/libxml2_2.12.8_amd64.deb\nSHA256: #{'c1' * 32}\n")
    answers = Answers.new("https://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.gz" => index)
    checkout("runtime/sources.yml" => TRIXIE_SOURCES) do |root|
      move = mover(root, answers, "debian-trixie-desktop-tools" => { "pins" => ["debian-trixie-desktop-tools"], "suites" => ["trixie"], "components" => ["main"], "ships" => false })
      move.call(finding("debian-trixie-desktop-tools", "2026-12-05", "2026-12-09"))

      expected = TRIXIE_SOURCES.sub("2026-12-05", "2026-12-09").sub("libxml2_2.12.7_amd64.deb: #{'a1' * 32}", "libxml2_2.12.8_amd64.deb: #{'c1' * 32}")
        .sub("20261201T000000Z", "20261209T235959Z")
      assert_equal expected, move.read("runtime/sources.yml")
    end
  end

  IMAGES = <<~YAML
    manylinux:
      version: 2026.11.21-1
      images:
        x86_64-linux: quay.io/pypa/manylinux_2_28_x86_64:2026.11.21-1@sha256:#{'11' * 32}
        aarch64-linux: quay.io/pypa/manylinux_2_28_aarch64:2026.11.21-1@sha256:#{'22' * 32}
  YAML

  def quay_tag(arch, tag, digest)
    url = "https://quay.io/api/v1/repository/pypa/manylinux_2_28_#{arch}/tag/?specificTag=#{tag}&onlyActiveTags=true"
    { url => JSON.generate("tags" => [{ "name" => tag, "manifest_digest" => "sha256:#{digest}" }], "page" => 1) }
  end

  def test_an_image_moves_its_tag_and_each_digest_from_quays_record_of_that_tag
    checkout("runtime/sources.yml" => IMAGES) do |root|
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(quay_tag("aarch64", "2026.12.01-1", "55" * 32)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1"))

      assert_equal IMAGES.gsub("2026.11.21-1", "2026.12.01-1").sub("11" * 32, "44" * 32).sub("22" * 32, "55" * 32), move.read("runtime/sources.yml")
      assert_empty answers.downloaded
    end
  end

  def test_an_image_whose_new_tag_quay_does_not_list_moves_nothing
    checkout("runtime/sources.yml" => IMAGES) do |root|
      empty = "https://quay.io/api/v1/repository/pypa/manylinux_2_28_aarch64/tag/?specificTag=2026.12.01-1&onlyActiveTags=true"
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(empty => JSON.generate("tags" => [], "page" => 1)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      error = assert_raises(PinMove::Error) { move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1")) }

      assert_equal "#{empty} lists no tag 2026.12.01-1", error.message
      assert_equal IMAGES, move.read("runtime/sources.yml")
    end
  end

  def test_an_image_on_a_registry_the_move_cannot_ask_stops_it
    sources = IMAGES.sub("quay.io/pypa/manylinux_2_28_aarch64", "ghcr.io/pypa/manylinux_2_28_aarch64")
    checkout("runtime/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32)), "manylinux" => { "hold" => nil })
      error = assert_raises(PinMove::Error) { move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1")) }

      assert_match(%r{\Aghcr\.io/pypa/manylinux_2_28_aarch64 is on no registry the move can ask for a digest}, error.message)
    end
  end

  HUB_IMAGES = <<~YAML
    images:
      alpine:
        version: 3.24.3
        image: alpine:3.24.3@sha256:#{'66' * 32}
      debian-trixie-slim:
        version: "2026-11-17"
        image: debian:trixie-slim@sha256:#{'77' * 32}
  YAML

  def hub_tag(repository, tag, digest)
    { "https://hub.docker.com/v2/namespaces/library/repositories/#{repository}/tags/#{tag}" => JSON.generate("name" => tag, "digest" => "sha256:#{digest}") }
  end

  def hub_entries
    listed = { "page" => "https://hub.docker.com/", "pattern" => "(?<version>.)", "ships" => false }
    { "alpine" => listed.merge("pins" => ["images.alpine"]), "debian-trixie-slim" => listed.merge("pins" => ["images.debian-trixie-slim"]) }
  end

  def test_an_image_on_docker_hub_moves_its_tag_and_its_digest_from_hubs_record_of_that_tag
    checkout("runtime/sources.yml" => HUB_IMAGES) do |root|
      answers = Answers.new(hub_tag("alpine", "3.24.4", "88" * 32))
      move = mover(root, answers, hub_entries)
      changed = move.call(finding("alpine", "3.24.3", "3.24.4"))

      assert_equal HUB_IMAGES.gsub("3.24.3", "3.24.4").sub("66" * 32, "88" * 32), move.read("runtime/sources.yml")
      assert_equal ["runtime/sources.yml"], changed.keys
    end
  end

  def test_an_image_under_a_tag_that_moves_takes_the_digest_the_tag_names_now
    checkout("runtime/sources.yml" => HUB_IMAGES) do |root|
      move = mover(root, Answers.new(hub_tag("debian", "trixie-slim", "99" * 32)), hub_entries)
      move.call(finding("debian-trixie-slim", "2026-11-17", "2026-12-01"))

      assert_equal HUB_IMAGES.sub("2026-11-17", "2026-12-01").sub("77" * 32, "99" * 32), move.read("runtime/sources.yml")
    end
  end

  def test_a_key_beside_the_url_that_the_move_cannot_know_stops_it
    sources = SOURCES.sub("version: 3.5.2\n    url:", "version: 3.5.2\n    file_sha256: 00\n    url:")
    checkout("runtime/sources.yml" => sources) do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new(LIBFFI => libffi_releases)).call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_match(/stands beside file_sha256, which a move cannot know\z/, error.message)
    end
  end

  NDK_LISTING = <<~XML
    <remotePackage path="ndk;31.0.2">
      <revision><major>31</major><minor>0</minor><micro>2</micro></revision>
      <channelRef ref="channel-0"/>
      <archives><archive><complete><url>android-ndk-r31-darwin.zip</url></complete></archive>
      <archive><complete><url>android-ndk-r31-linux.zip</url></complete></archive></archives>
    </remotePackage>
    <remotePackage path="ndk;31.0.1">
      <revision><major>31</major><minor>0</minor><micro>1</micro><preview>1</preview></revision>
      <channelRef ref="channel-0"/>
      <archives><archive><complete><url>android-ndk-r31-beta1-linux.zip</url></complete></archive></archives>
    </remotePackage>
  XML

  def test_the_ndk_moves_its_revision_and_the_release_name_its_listing_gives
    old = "https://dl.google.com/android/repository/android-ndk-r30-linux.zip"
    new = "https://dl.google.com/android/repository/android-ndk-r31-linux.zip"
    sources = "mobile:\n  ndk:\n    version: r30\n    revision: 30.0.16248370\n    hosts:\n      x86_64-linux:\n        url: #{old}\n        sha256: #{OLD_SHA256}\n"
    tool = "[tools.\"http:android-ndk\"]\nversion = \"r30\"\nplatforms.linux-x64 = { url = \"#{old}\", checksum = \"sha256:#{OLD_SHA256}\" }\n"
    files = {
"runtime/sources.yml" => sources,
"runtime/licenses.yml" => "components:\n  - id: compiler-rt-ndk\n    version: r30\n",
"mise.android.toml" => tool,
"ndk.rb" => "RECOMMENDED = \"30.0.16248370\"\n",
}
    checkout(files) do |root|
      entry = entries.fetch("ndk")
      move = mover(root, Answers.new({ entry.fetch("page") => NDK_LISTING }, new => "ab" * 32),
        "ndk" => {
"also" => { "ndk.rb" => ['RECOMMENDED = "(?<version>[^"]+)"'] },
"release" => entry.fetch("release").merge("also" => { "mise.android.toml" => ['version = "(?<version>[^"]+)"'] }),
})
      watched = PinWatch.new(sources: YAML.safe_load(sources), upstreams: [PinWatch::Upstream.from("ndk", entry)], unwatched: {})

      assert_equal "31.0.2", watched.run(Answers.new(entry.fetch("page") => NDK_LISTING)).first.newer, "a preview is not the NDK's next version"
      move.call(finding("ndk", "30.0.16248370", "31.0.2"))

      assert_equal "mobile:\n  ndk:\n    version: r31\n    revision: 31.0.2\n    hosts:\n      x86_64-linux:\n        url: #{new}\n        sha256: #{'ab' * 32}\n",
        move.read("runtime/sources.yml")
      assert_equal "[tools.\"http:android-ndk\"]\nversion = \"r31\"\nplatforms.linux-x64 = { url = \"#{new}\", checksum = \"sha256:#{'ab' * 32}\" }\n",
        move.read("mise.android.toml")
      assert_equal "RECOMMENDED = \"31.0.2\"\n", move.read("ndk.rb")
      assert_includes move.read("runtime/licenses.yml"), "version: r31\n"
      assert_includes move.read("CHANGELOG.md"), "- NDK r31, from r30.\n"
    end
  end

  LLVM = "https://api.github.com/repos/llvm/llvm-project/releases?per_page=100"
  LLVM_OLD = "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.4/clang+llvm-23.1.4-x86_64-pc-windows-msvc.tar.zst"
  LLVM_NEW = "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.5/clang+llvm-23.1.5-x86_64-pc-windows-msvc.tar.zst"
  LLVM_SCRIPT = "https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-23.1.5/llvm/utils/release/build_llvm_release.bat"

  # llvm-readobj is one file of LLVM's archive: the move hashes that
  # file, and reads the zlib and Zstandard it links from LLVM's release
  # script at the new tag, whose lines end in CR LF. GitHub lists the
  # asset with its + escaped, as %2B.
  def test_llvm_readobj_moves_the_file_it_takes_from_the_archive_and_the_libraries_it_links
    sources = "llvm-readobj:\n  version: 23.1.4\n  url: #{LLVM_OLD}\n  sha256: #{OLD_SHA256}\n" \
      "  path: clang+llvm-23.1.4-x86_64-pc-windows-msvc/bin/llvm-readobj.exe\n  file_sha256: #{'0f' * 32}\n"
    licenses = <<~YAML
      components:
        - id: llvm-readobj
          version: 23.1.4
          download: https://github.com/llvm/llvm-project/releases/tag/llvmorg-23.1.4
          sha256:
            tools/llvm-readobj.exe: #{'0f' * 32}

        - id: zlib-llvm-readobj
          version: 1.3.2
          download: https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.gz
          embedded:
            - evidence: "deflate 1.3.2 "

        - id: zstd-llvm-readobj
          version: 1.5.7
          download: https://github.com/facebook/zstd/releases/tag/v1.5.7
    YAML
    releases = JSON.generate([{ "tag_name" => "llvmorg-23.1.5", "assets" => [{ "browser_download_url" => LLVM_NEW.sub("clang+llvm", "clang%2Bllvm"), "digest" => "sha256:#{'ab' * 32}" }] }])
    answers = Answers.new({ LLVM => releases, LLVM_SCRIPT => "set zlib_version=1.3.3\r\nset zstd_version=1.5.7\r\n" },
      [LLVM_NEW, "clang+llvm-23.1.5-x86_64-pc-windows-msvc/bin/llvm-readobj.exe"] => "cd" * 32)
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => licenses) do |root|
      move = PinMove.new(root, entries, answers)
      move.call(finding("llvm-readobj", "23.1.4", "23.1.5"))

      assert_equal "llvm-readobj:\n  version: 23.1.5\n  url: #{LLVM_NEW}\n  sha256: #{'ab' * 32}\n" \
        "  path: clang+llvm-23.1.5-x86_64-pc-windows-msvc/bin/llvm-readobj.exe\n  file_sha256: #{'cd' * 32}\n", move.read("runtime/sources.yml")
      assert_equal licenses.gsub("23.1.4", "23.1.5").gsub("0f" * 32, "cd" * 32).gsub("1.3.2", "1.3.3"), move.read("runtime/licenses.yml")
      assert_equal [LLVM_NEW], answers.downloaded, "the archive is downloaded once, for its file; GitHub records its own SHA-256"
      assert_includes move.read("CHANGELOG.md"), "- llvm-readobj 23.1.5, from 23.1.4.\n"
    end
  end

  OUTFIT = "https://github.com/outfit-rb/builds/releases/download"
  OUTFIT_WORKFLOW = "https://raw.githubusercontent.com/outfit-rb/builds/v{version}/.github/workflows/ci.yml"

  # An outfit pin holding the files of two platforms, a ruby with its
  # notices and SBOM each, as runtime/sources.yml pins Outfit's: the
  # android notices of both kinds of runtime are one file.
  def outfit_sources(release: "0.1.0", ruby: "4.1.0-dev")
    file = lambda do |indent, name, sha256|
      ["url: #{OUTFIT}/v#{release}/ruby-#{ruby}.#{name}", "sha256: #{sha256}"].map { |line| "#{' ' * indent}#{line}\n" }.join
    end
    <<~YAML + outfit_platforms(file) + outfit_source + outfit_build_tools
      # Outfit's rubies.
      outfit:
        version: #{release}
        platforms:
    YAML
  end

  OUTFIT_OLD_REVISION = "aaaaaaaaaa"
  OUTFIT_NEW_REVISION = "bbbbbbbbbb"
  RUBY_ARCHIVES = "https://github.com/ruby/ruby/archive"
  OUTFIT_OLD_BUNDLER = "4.1.1"
  OUTFIT_NEW_BUNDLER = "4.1.2"

  # The pages that give the Bundler of Outfit's rubies, as
  # runtime/upstreams.yml lists them, with a line that names Bundler beside
  # a Fledge version and a line with a Ruby's, which a move leaves.
  OUTFIT_PAGES = {
    "README.md" => "Install it with Bundler #{OUTFIT_OLD_BUNDLER} in Fledge 0.19.1:\n\n$ gem install bundler -v #{OUTFIT_OLD_BUNDLER}\n\nRuby #{OUTFIT_OLD_BUNDLER}\n",
    "docs/tutorial.md" => "It ends with `BUNDLED WITH #{OUTFIT_OLD_BUNDLER}`, so `bundle` runs Bundler #{OUTFIT_OLD_BUNDLER}.\n",
  }.freeze

  OUTFIT_OLD_BUNDLER_SHA256 = "c1" * 32
  OUTFIT_NEW_BUNDLER_SHA256 = "c2" * 32
  BUNDLER_GEMS = "https://rubygems.org/gems"
  RUBYGEMS_API = "https://rubygems.org/api/v2/rubygems"

  # Fledge's Gemfile.lock, which locks the Bundler of Outfit's rubies, as a
  # move of them moves it, beside a gem whose version is the same, and
  # another whose version is not.
  OUTFIT_LOCK = {
    "Gemfile" => "",
    "Gemfile.lock" => <<~LOCK,
      CHECKSUMS
        bigdecimal (#{OUTFIT_OLD_BUNDLER}) sha256=#{'b1' * 32}
        bundler (#{OUTFIT_OLD_BUNDLER}) sha256=#{OUTFIT_OLD_BUNDLER_SHA256}
        rake (13.3.0) sha256=#{'b2' * 32}

      BUNDLED WITH
        #{OUTFIT_OLD_BUNDLER}
    LOCK
  }.freeze

  # An example that pins fiddle, which Ruby bundles, needs rexml through
  # another gem, at the version the release carries already, and pins
  # minitest for its tests alone.
  OUTFIT_EXAMPLE = {
    "examples/basket/Gemfile" => "gem \"fiddle\", \"1.1.8\"\ngem \"etcetera\"\n\ngroup :test do\n  gem \"minitest\", \"5.27.0\"\nend\n",
    "examples/basket/Gemfile.lock" => <<~LOCK,
      GEM
        specs:
          etcetera (0.12.0)
            fiddle (~> 1.1)
            rexml
          fiddle (1.1.8)
          minitest (5.27.0)
          rexml (3.4.4)

      DEPENDENCIES
        etcetera
        fiddle (= 1.1.8)
        minitest (= 5.27.0)

      CHECKSUMS
        fiddle (1.1.8) sha256=#{'e8' * 32}
        minitest (5.27.0) sha256=#{'e5' * 32}
        rexml (3.4.4) sha256=#{'e4' * 32}
    LOCK
  }.freeze

  # mise.toml's Ruby, Outfit's default ruby of x86_64 Linux from the
  # release outfit_sources pins, which a move of outfit moves with it.
  def self.outfit_mise(release, sha256)
    url = "#{OUTFIT}/v#{release}/ruby-4.1.0-dev.x86_64_linux.tar.gz"
    %([tools."http:outfit-ruby"]\nversion = "#{release}"\nplatforms.linux-x64 = { url = "#{url}", checksum = "sha256:#{sha256}" }\n)
  end

  OUTFIT_MISE = { "mise.toml" => outfit_mise("0.1.0", "aa" * 32) }.freeze

  # The pin of the source of the Ruby the release holds, which a move of
  # outfit moves with it.
  def outfit_source(release: "0.1.0")
    <<~YAML
      outfit-ruby-source:
        version: #{release}
        revision: #{OUTFIT_OLD_REVISION}
        bundler: #{OUTFIT_OLD_BUNDLER}
        url: #{RUBY_ARCHIVES}/#{OUTFIT_OLD_REVISION}.tar.gz
        sha256: #{'d5' * 32}
    YAML
  end

  OUTFIT_OLD_BUILD_TOOLS = "a" * 40
  OUTFIT_NEW_BUILD_TOOLS = "b" * 40
  BUILD_TOOLS_ARCHIVES = "https://github.com/outfit-rb/build-tools/archive"

  # The pin of the code that built the release, which a move of outfit
  # moves with it.
  def outfit_build_tools(release: "0.1.0")
    <<~YAML
      outfit-build-tools:
        version: #{release}
        revision: "#{OUTFIT_OLD_BUILD_TOOLS}"
        url: #{BUILD_TOOLS_ARCHIVES}/#{OUTFIT_OLD_BUILD_TOOLS}.tar.gz
        sha256: #{'a5' * 32}
    YAML
  end

  # The workflow of Outfit's release +release+ as it calls the builder at
  # each of +revisions+.
  def outfit_workflow(*revisions)
    revisions.map { |revision| "    uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{revision} # v0.19.1\n" }.join
  end

  def outfit_platforms(file)
    "    x86_64-linux:\n      default:\n#{file.(8, 'x86_64_linux.tar.gz', 'aa' * 32)}" \
      "        notices:\n#{file.(10, 'x86_64_linux.notices.txt', 'bb' * 32)}" \
      "        sbom:\n#{file.(10, 'x86_64_linux.spdx.json', 'cc' * 32)}" \
      "    android:\n      default:\n#{file.(8, 'android.tar.gz', 'dd' * 32)}" \
      "        notices:\n#{file.(10, 'android.notices.txt', 'ee' * 32)}" \
      "      optin:\n#{file.(8, 'android_optin.tar.gz', 'ff' * 32)}" \
      "        notices:\n#{file.(10, 'android_optin.notices.txt', 'ee' * 32)}"
  end

  # The SHA256SUMS of Outfit's release +release+, as the new SHA-256s
  # each file of the pin takes.
  OUTFIT_NEW = {
"x86_64_linux.tar.gz" => "1a",
"x86_64_linux.notices.txt" => "2b",
"x86_64_linux.spdx.json" => "3c",
"android.tar.gz" => "4d",
"android.notices.txt" => "5e",
"android_optin.tar.gz" => "6f",
"android_optin.notices.txt" => "5e",
}.freeze

  def outfit_sums(release, ruby: "4.1.0-dev", only: OUTFIT_NEW.keys, shas: OUTFIT_NEW)
    listed = only.map { |role| "#{shas.fetch(role) * 32}  ruby-#{ruby}.#{role}\n" }
    { "#{OUTFIT}/v#{release}/SHA256SUMS" => "#{listed.join}#{'9a' * 32}  ruby-#{ruby}.ios.tar.gz\n" }
  end

  # An SBOM of Outfit's release +release+, as the release's files list one,
  # whose package for Ruby is of +revision+.
  def outfit_sbom(revision, ruby: "4.1.0-dev", bundler: OUTFIT_NEW_BUNDLER, gems: {})
    JSON.generate("packages" => [
      *gems.map { |name, version| { "name" => name, "versionInfo" => version } },
      { "name" => "ruby-x86_64_linux", "versionInfo" => "c0ffee" },
      { "name" => "bundler (default gem)", "versionInfo" => bundler },
      { "name" => "bundler-audit (bundled gem)", "versionInfo" => "0.9.2" },
      { "name" => "Ruby, with the third-party code its LEGAL lists (Onigmo, and others)", "versionInfo" => "#{ruby} (#{revision})" },
      { "name" => "OpenSSL, compiled into Ruby's openssl extension", "versionInfo" => "3.5.10" },
    ])
  end

  # What upstream answers for a move of outfit to +release+, which was
  # built from +revision+ of Ruby: its SHA256SUMS, its SBOM, and the
  # SHA-256 of that revision's archive.
  def outfit_answers(release, ruby: "4.1.0-dev", revision: OUTFIT_NEW_REVISION, sums: outfit_sums(release, ruby:), bundler: OUTFIT_NEW_BUNDLER,
    build_tools: [OUTFIT_NEW_BUILD_TOOLS], gems: {}, releases: {}
  )
    bodies = sums.merge("#{OUTFIT}/v#{release}/ruby-#{ruby}.x86_64_linux.spdx.json" => outfit_sbom(revision, ruby:, bundler:, gems:),
      OUTFIT_WORKFLOW.sub("{version}", release) => outfit_workflow(*build_tools), **releases)
    Answers.new(bodies, "#{RUBY_ARCHIVES}/#{revision}.tar.gz" => "ee" * 32, "#{BUILD_TOOLS_ARCHIVES}/#{OUTFIT_NEW_BUILD_TOOLS}.tar.gz" => "f6" * 32,
      "#{BUNDLER_GEMS}/bundler-#{bundler}.gem" => OUTFIT_NEW_BUNDLER_SHA256)
  end

  # Moves outfit from 0.1.0 to +to+ in a checkout of outfit_sources, and
  # yields the move and the checkout's root.
  def move_outfit(to = "0.1.1", ruby: "4.1.0-dev", revision: OUTFIT_NEW_REVISION, sums: outfit_sums(to, ruby:), changelog: CHANGELOG, bundler: OUTFIT_NEW_BUNDLER)
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => changelog }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      move = PinMove.new(root, outfit_entries, outfit_answers(to, ruby:, revision:, sums:, bundler:))
      move.call(finding("outfit", "0.1.0", to))
      yield move, root
    end
  end

  def test_outfit_moves_each_file_of_the_pin_to_the_file_of_the_new_release_that_is_the_same_thing_with_its_sha256_from_sha256sums
    move_outfit do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit")
      urls = moved.dig("platforms", "x86_64-linux", "default")

      assert_equal "0.1.1", moved.fetch("version")
      assert_equal ["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.tar.gz", "1a" * 32], urls.values_at("url", "sha256")
      assert_equal ["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.notices.txt", "2b" * 32], urls.fetch("notices").values_at("url", "sha256")
      assert_equal ["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.spdx.json", "3c" * 32], urls.fetch("sbom").values_at("url", "sha256")
      assert_equal "6f" * 32, moved.dig("platforms", "android", "optin", "sha256")
      assert_includes move.read("runtime/sources.yml"), "# Outfit's rubies.\noutfit:\n"
    end
  end

  # Fledge's tools run on mise.toml's Ruby, Outfit's default ruby, which
  # moves with the runtimes' in the same commit.
  def test_outfit_moves_mise_toml_s_ruby_with_the_runtimes
    move_outfit do |move|
      assert_equal PinMoveTest.outfit_mise("0.1.1", "1a" * 32), move.read("mise.toml")
    end
  end

  # Outfit's file names hold the Ruby a release was built from, so a
  # release of a new Ruby has new names; a move cannot write them by
  # replacing the old release's version in the old name.
  def test_outfit_moves_to_the_names_of_the_ruby_the_new_release_holds
    move_outfit("0.2.0", ruby: "4.1.0") do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit")

      assert_equal "#{OUTFIT}/v0.2.0/ruby-4.1.0.android.tar.gz", moved.dig("platforms", "android", "default", "url")
      refute_includes move.read("runtime/sources.yml"), "4.1.0-dev"
    end
  end

  def test_two_files_that_share_a_sha256_move_to_the_one_the_release_gives_both
    move_outfit do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit").fetch("platforms").fetch("android")

      assert_equal %w[5e 5e], [moved.dig("default", "notices", "sha256"), moved.dig("optin", "notices", "sha256")].map { |sha256| sha256[0, 2] }
    end
  end

  def test_two_files_that_share_a_sha256_move_each_to_the_one_the_release_gives_it
    shas = OUTFIT_NEW.merge("android_optin.notices.txt" => "7a")
    move_outfit(sums: outfit_sums("0.1.1", shas:)) do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit").fetch("platforms").fetch("android")

      assert_equal %w[5e 7a], [moved.dig("default", "notices", "sha256"), moved.dig("optin", "notices", "sha256")].map { |sha256| sha256[0, 2] }
    end
  end

  def test_a_file_the_release_gives_the_sha256_it_has_is_left_as_it_is
    shas = OUTFIT_NEW.merge("x86_64_linux.notices.txt" => "bb")
    move_outfit(sums: outfit_sums("0.1.1", shas:)) do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).dig("outfit", "platforms", "x86_64-linux", "default", "notices")

      assert_equal ["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.notices.txt", "bb" * 32], moved.values_at("url", "sha256")
    end
  end

  def test_a_file_pinned_where_the_move_cannot_find_its_lines_moves_nothing
    flow = outfit_sources.sub(/^( +)notices:\n +url: (\S+)\n +sha256: (\S+)\n/) { "#{Regexp.last_match(1)}notices: {url: #{Regexp.last_match(2)}, sha256: #{Regexp.last_match(3)}}\n" }
    checkout({ "runtime/sources.yml" => flow }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      error = assert_raises(PinMove::Error) { PinMove.new(root, outfit_entries, outfit_answers("0.1.1")).call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_includes error.message, "runtime/sources.yml's outfit.platforms.x86_64-linux.default.notices has no"
    end
  end

  def test_a_release_that_has_no_file_with_a_role_the_pin_holds_moves_nothing
    sums = outfit_sums("0.1.1", only: OUTFIT_NEW.keys - ["android.notices.txt"])
    error = assert_raises(PinMove::Error) { move_outfit(sums:) { nil } }

    assert_includes error.message, "0 files of the release have the role android.notices.txt"
  end

  def test_a_file_that_stands_in_no_folder_of_its_release_moves_nothing
    sources = outfit_sources.gsub("/v0.1.0/", "/latest/").sub("ruby-4.1.0-dev.x86_64_linux.tar.gz", "ruby-0.1.0.x86_64_linux.tar.gz")
    checkout("runtime/sources.yml" => sources) do |root|
      move = PinMove.new(root, outfit_entries, outfit_answers("0.1.1"))
      error = assert_raises(PinMove::Error) { move.call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_equal "#{OUTFIT}/latest/ruby-0.1.0.x86_64_linux.tar.gz stands in no folder that names 0.1.0", error.message
    end
  end

  def test_a_release_whose_sha256sums_lists_nothing_moves_nothing
    error = assert_raises(PinMove::Error) { move_outfit(sums: { "#{OUTFIT}/v0.1.1/SHA256SUMS" => "Not Found" }) { nil } }

    assert_includes error.message, "lists no file with a SHA-256"
  end

  def test_each_sha256sums_is_read_once_for_the_files_of_its_release
    checkout({ "runtime/sources.yml" => outfit_sources }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      answers = outfit_answers("0.1.1")
      asked = []
      answers.define_singleton_method(:call) { |url| super(url).tap { asked << url } }
      PinMove.new(root, outfit_entries, answers).call(finding("outfit", "0.1.0", "0.1.1"))

      assert_equal ["#{OUTFIT}/v0.1.1/SHA256SUMS"], asked.grep(/SHA256SUMS/)
    end
  end

  def test_a_move_of_outfit_to_a_release_of_the_same_ruby_is_a_plain_changelog_entry
    move_outfit do |move|
      assert_includes move.read("CHANGELOG.md"), "### Changed\n\n- Outfit's rubies 0.1.1, from 0.1.0.\n"
      refute_includes move.read("CHANGELOG.md"), "Breaking"
    end
  end

  # runtime/upstreams.yml's outfit says a move that changes the minor
  # version of Ruby is breaking, and why.
  def test_a_move_of_outfit_to_a_release_of_a_new_minor_of_ruby_is_a_breaking_changelog_entry
    reason = entries.fetch("outfit").dig("breaking", "reason")
    move_outfit("0.2.0", ruby: "4.2.0-dev") do |move|
      assert_includes move.read("CHANGELOG.md"), "### Changed\n\n- **Breaking:** Outfit's rubies 0.2.0, from 0.1.0. #{reason}\n"
    end
  end

  def test_a_breaking_entry_stays_breaking_when_a_later_move_before_the_release_is_not
    reason = entries.fetch("outfit").dig("breaking", "reason")
    move_outfit("0.2.0", ruby: "4.2.0-dev") do |move, root|
      later = PinMove.new(root, outfit_entries, outfit_answers("0.2.1", ruby: "4.2.0-dev"))
      move.save
      later.call(finding("outfit", "0.2.0", "0.2.1"))

      assert_includes later.read("CHANGELOG.md"), "- **Breaking:** Outfit's rubies 0.2.1, from 0.1.0. #{reason}\n"
      assert_equal 1, later.read("CHANGELOG.md").scan("Outfit's rubies").size
    end
  end

  def test_a_plain_entry_becomes_breaking_when_a_later_move_before_the_release_is
    move_outfit do |move, root|
      later = PinMove.new(root, outfit_entries, outfit_answers("0.2.0", ruby: "4.2.0-dev"))
      move.save
      later.call(finding("outfit", "0.1.1", "0.2.0"))

      assert_includes later.read("CHANGELOG.md"), "- **Breaking:** Outfit's rubies 0.2.0, from 0.1.0. "
      assert_equal 1, later.read("CHANGELOG.md").scan("Outfit's rubies").size
    end
  end

  # CHANGELOG with +entry+ under its unreleased changes.
  def changelog_with(entry) = CHANGELOG.sub("### Fixed\n") { "### Changed\n\n#{entry}\n### Fixed\n" }

  # What a person added to an entry, such as what a developer owes for a
  # library the move brought in, outlasts every later move of the pin.
  def test_a_later_move_keeps_what_a_person_wrote_after_the_version_an_entry_moved_from
    entry = "- Outfit's rubies 0.1.0, from 0.0.9. Read [what GMP's license asks](docs/gmp.md) (\\1).\n  It is under the LGPL.\n"
    move_outfit(changelog: changelog_with(entry)) do |move|
      assert_includes move.read("CHANGELOG.md"), "### Changed\n\n#{entry.sub('0.1.0', '0.1.1')}\n### Fixed\n"
    end
  end

  def test_a_later_move_keeps_what_a_person_wrote_after_a_breaking_entrys_reason
    reason = entries.fetch("outfit").dig("breaking", "reason")
    entry = "- **Breaking:** Outfit's rubies 0.1.0, from 0.0.9. #{reason} Apps now hold GMP.\n"
    changelog = changelog_with(entry)
    move_outfit("0.2.0", ruby: "4.2.0-dev", changelog:) do |move|
      assert_includes move.read("CHANGELOG.md"), entry.sub("0.1.0", "0.2.0")
    end
  end

  def test_a_breaking_move_puts_its_reason_before_what_a_person_wrote_in_a_plain_entry
    reason = entries.fetch("outfit").dig("breaking", "reason")
    entry = "- Outfit's rubies 0.1.0, from 0.0.9. Apps now hold GMP.\n"
    changelog = changelog_with(entry)
    move_outfit("0.2.0", ruby: "4.2.0-dev", changelog:) do |move|
      assert_includes move.read("CHANGELOG.md"), "- **Breaking:** Outfit's rubies 0.2.0, from 0.0.9. #{reason} Apps now hold GMP.\n"
    end
  end

  # outfit-rb/builds holds Ruby's newest release, previews and release
  # candidates included, so one pin goes from a preview to a release and to
  # each release after it, and only a new minor is breaking.
  def test_outfit_moves_from_a_preview_through_a_release_candidate_to_each_release_with_its_revision_and_bundler
    releases = [["4.1.0-rc1", "0.4.0", "1" * 10, "4.1.3"], ["4.1.0", "0.5.0", "2" * 10, "4.1.4"], ["4.1.1", "0.6.0", "3" * 10, "4.1.5"], ["4.2.0", "0.7.0", "4" * 10, "4.2.0"]]
    checkout({ "runtime/sources.yml" => outfit_sources(ruby: "4.1.0-preview2"), "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      releases.reduce("0.1.0") do |from, (ruby, to, revision, bundler)|
        File.write(File.join(root, "CHANGELOG.md"), CHANGELOG)
        move = PinMove.new(root, outfit_entries, outfit_answers(to, ruby:, revision:, bundler:))
        move.call(finding("outfit", from, to))
        move.save
        pins = YAML.safe_load_file(File.join(root, "runtime/sources.yml"))

        assert_equal "#{OUTFIT}/v#{to}/ruby-#{ruby}.x86_64_linux.tar.gz", pins.dig("outfit", "platforms", "x86_64-linux", "default", "url")
        assert_equal [to, revision, bundler], pins.fetch("outfit-ruby-source").values_at("version", "revision", "bundler")
        assert_match(/^- #{'\*\*Breaking:\*\* ' if ruby == '4.2.0'}Outfit's rubies #{to}, from #{from}\./, File.read(File.join(root, "CHANGELOG.md")), ruby)
        to
      end
    end
  end

  # An example is what a developer copies, and a lockfile of it that locks
  # another version of a gem Ruby carries, such as fiddle, can't build with
  # the runtimes of the release it ships with.
  def test_outfit_moves_each_example_to_the_versions_of_the_gems_its_sboms_list
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK, OUTFIT_EXAMPLE)) do |root|
      listed = { "fiddle (bundled gem)" => "1.1.9", "json (default gem)" => "3.0.0", "minitest (bundled gem)" => "6.1.0", "rexml (bundled gem)" => "3.4.4" }
      answers = outfit_answers("0.1.1", gems: listed, releases: { "#{RUBYGEMS_API}/fiddle/versions/1.1.9.json" => rubygems_release("f9" * 32) })
      move = PinMove.new(root, outfit_entries, answers)
      move.call(finding("outfit", "0.1.0", "0.1.1"))

      lockfile = OUTFIT_EXAMPLE.fetch("examples/basket/Gemfile.lock").gsub("1.1.8", "1.1.9").sub("e8" * 32, "f9" * 32)
      assert_equal lockfile, move.read("examples/basket/Gemfile.lock")
      assert_equal OUTFIT_EXAMPLE.fetch("examples/basket/Gemfile").sub("1.1.8", "1.1.9"), move.read("examples/basket/Gemfile")
    end
  end

  # Fledge's tools run on the release's Ruby, and Fledge builds itself as
  # an app on its runtimes, so its own lockfile moves as an example's does.
  def test_outfit_moves_fledges_own_lockfile_to_the_versions_of_the_gems_its_sboms_list
    fledge = {
      "Gemfile" => "gem \"fiddle\"\n",
      "Gemfile.lock" => "GEM\n  specs:\n    fiddle (1.1.8)\n\nDEPENDENCIES\n  fiddle\n\nCHECKSUMS\n  fiddle (1.1.8) sha256=#{'e8' * 32}\n",
    }
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, fledge)) do |root|
      answers = outfit_answers("0.1.1", gems: { "fiddle (bundled gem)" => "1.1.9" }, releases: { "#{RUBYGEMS_API}/fiddle/versions/1.1.9.json" => rubygems_release("f9" * 32) },
        bundler: OUTFIT_OLD_BUNDLER)
      move = PinMove.new(root, outfit_entries, answers)
      move.call(finding("outfit", "0.1.0", "0.1.1"))

      assert_equal fledge.fetch("Gemfile.lock").gsub("1.1.8", "1.1.9").sub("e8" * 32, "f9" * 32), move.read("Gemfile.lock")
    end
  end

  # A version whose gem needs one the lockfile has no release of can't be
  # written into it.
  def test_a_version_that_needs_a_gem_the_lockfile_lacks_stops_the_move
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK, OUTFIT_EXAMPLE)) do |root|
      release = rubygems_release("f9" * 32, { "rexml" => ">= 3.0", "prism" => ">= 1.5, < 3" })
      answers = outfit_answers("0.1.1", gems: { "fiddle (bundled gem)" => "1.1.9" }, releases: { "#{RUBYGEMS_API}/fiddle/versions/1.1.9.json" => release })
      move = PinMove.new(root, outfit_entries, answers)

      error = assert_raises(PinMove::Error) { move.call(finding("outfit", "0.1.0", "0.1.1")) }
      assert_equal "examples/basket/Gemfile.lock lacks prism >= 1.5, < 3, which fiddle 1.1.9 needs", error.message
      assert_equal OUTFIT_EXAMPLE.fetch("examples/basket/Gemfile.lock"), move.read("examples/basket/Gemfile.lock")
    end
  end

  # What RubyGems.org's API answers for a release of a gem with the
  # SHA-256 +sha+ that needs +dependencies+.
  def rubygems_release(sha, dependencies = {})
    JSON.generate("sha" => sha, "dependencies" => { "runtime" => dependencies.map { |name, needs| { "name" => name, "requirements" => needs } } })
  end

  def test_sboms_that_list_two_versions_of_a_gem_move_nothing
    rule = PinWatch::Upstream.from("outfit", entries.fetch("outfit")).source.lockfiles
    listed = [outfit_sbom(OUTFIT_NEW_REVISION, gems: { "fiddle (bundled gem)" => "1.1.9" }), outfit_sbom(OUTFIT_NEW_REVISION, gems: { "fiddle (bundled gem)" => "1.2.0" })]

    error = assert_raises(PinWatch::Error) { rule.carried({ "one" => listed.first, "two" => listed.last }) }
    assert_equal "the release's SBOMs list fiddle at 1.1.9 and at 1.2.0", error.message
  end

  # The ruby/spec check takes its specs from the source of the revision of
  # Ruby that Outfit's release was built from, which the release's SBOMs
  # name.
  def test_outfit_moves_the_source_of_its_ruby_to_the_revision_the_release_names
    move_outfit do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit-ruby-source")

      assert_equal ["0.1.1", OUTFIT_NEW_REVISION, "#{RUBY_ARCHIVES}/#{OUTFIT_NEW_REVISION}.tar.gz", "ee" * 32],
        moved.values_at("version", "revision", "url", "sha256")
      assert_includes move.read("runtime/sources.yml"), "# Outfit's rubies.\noutfit:\n"
    end
  end

  # The ruby/spec check takes the lists of examples that may fail on a phone
  # from the code that built the release, at the commit the release's
  # workflow calls the builder at.
  def test_outfit_moves_the_pin_of_its_build_tools_to_the_commit_the_release_names
    move_outfit do |move|
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit-build-tools")

      assert_equal ["0.1.1", OUTFIT_NEW_BUILD_TOOLS, "#{BUILD_TOOLS_ARCHIVES}/#{OUTFIT_NEW_BUILD_TOOLS}.tar.gz", "f6" * 32],
        moved.values_at("version", "revision", "url", "sha256")
    end
  end

  def test_a_release_built_by_the_commit_the_pin_holds_leaves_its_archive_and_downloads_nothing
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      answers = outfit_answers("0.1.1", build_tools: [OUTFIT_OLD_BUILD_TOOLS, OUTFIT_OLD_BUILD_TOOLS])
      move = PinMove.new(root, outfit_entries, answers)
      move.call(finding("outfit", "0.1.0", "0.1.1"))
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit-build-tools")

      assert_equal ["0.1.1", OUTFIT_OLD_BUILD_TOOLS, "a5" * 32], moved.values_at("version", "revision", "sha256")
      refute_includes answers.downloaded, "#{BUILD_TOOLS_ARCHIVES}/#{OUTFIT_NEW_BUILD_TOOLS}.tar.gz"
    end
  end

  def test_a_release_whose_workflow_names_no_commit_or_two_moves_nothing
    [[], [OUTFIT_NEW_BUILD_TOOLS, "c" * 40]].each do |named|
      checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
        move = PinMove.new(root, outfit_entries, outfit_answers("0.1.1", build_tools: named))
        error = assert_raises(PinMove::Error) { move.call(finding("outfit", "0.1.0", "0.1.1")) }

        assert_includes error.message, "calls the builder at #{named.size} commits, not one"
      end
    end
  end

  # YAML reads a run of digits as a number, and one in a hundred of Git's
  # ten-digit revisions has no letter.
  def test_a_revision_of_digits_alone_is_pinned_as_text
    move_outfit(revision: "0123456701") do |move|
      assert_equal "0123456701", YAML.safe_load(move.read("runtime/sources.yml")).dig("outfit-ruby-source", "revision")
    end
  end

  # The pages that tell a developer to install Bundler give the version
  # the release's SBOMs list for the Ruby's default Bundler, which the pin
  # records.
  def test_outfit_moves_the_bundler_its_pin_records_and_every_page_gives_to_the_one_the_sboms_list
    move_outfit do |move, root|
      move.save

      assert_equal OUTFIT_NEW_BUNDLER, YAML.safe_load(move.read("runtime/sources.yml")).dig("outfit-ruby-source", "bundler")
      moved = {
        "README.md" => "Install it with Bundler 4.1.2 in Fledge 0.19.1:\n\n$ gem install bundler -v 4.1.2\n\nRuby 4.1.1\n",
        "docs/tutorial.md" => "It ends with `BUNDLED WITH 4.1.2`, so `bundle` runs Bundler 4.1.2.\n",
      }

      assert_equal moved, OUTFIT_PAGES.keys.to_h { |path| [path, File.read(File.join(root, path))] }
      assert_includes move.read("README.md"), "in Fledge 0.19.1:"
    end
  end

  # A fixture locks no Bundler (test/fixture_lockfiles_test.rb), so a move
  # to another Bundler rewrites Fledge's Gemfile.lock alone, to the
  # Bundler the pin records, which test/fixture_lockfiles_test.rb holds it
  # to.
  def test_outfit_moves_the_bundler_fledge_locks_to_the_one_the_sboms_list_with_the_sha256_of_its_gem_file
    move_outfit do |move|
      lock = move.read("Gemfile.lock")

      assert_equal OUTFIT_LOCK.fetch("Gemfile.lock").sub("bundler (#{OUTFIT_OLD_BUNDLER}) sha256=#{OUTFIT_OLD_BUNDLER_SHA256}",
        "bundler (#{OUTFIT_NEW_BUNDLER}) sha256=#{OUTFIT_NEW_BUNDLER_SHA256}").sub("BUNDLED WITH\n  #{OUTFIT_OLD_BUNDLER}", "BUNDLED WITH\n  #{OUTFIT_NEW_BUNDLER}"), lock
      assert_equal OUTFIT_NEW_BUNDLER, lock[/^BUNDLED WITH\n  (\S+)/, 1]
      assert_equal OUTFIT_NEW_BUNDLER, YAML.safe_load(move.read("runtime/sources.yml")).dig("outfit-ruby-source", "bundler")
    end
  end

  def test_a_release_of_the_bundler_the_pin_records_leaves_the_pages
    move_outfit(bundler: OUTFIT_OLD_BUNDLER) do |move|
      assert_equal OUTFIT_NEW_REVISION, YAML.safe_load(move.read("runtime/sources.yml")).dig("outfit-ruby-source", "revision")
      assert_equal OUTFIT_PAGES, OUTFIT_PAGES.keys.to_h { |path| [path, move.read(path)] }
    end
  end

  def test_a_release_whose_sboms_list_two_versions_of_bundler_moves_nothing
    checkout({ "runtime/sources.yml" => outfit_sources }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      sources = outfit_sources.sub("    android:", "    arm64-darwin:\n      default:\n        sbom:\n          url: #{OUTFIT}/v0.1.0/ruby-4.1.0-dev.macos.spdx.json\n          sha256: #{'c1' * 32}\n    android:")
      File.write(File.join(root, "runtime/sources.yml"), sources)
      answers = outfit_answers("0.1.1")
      bodies = answers.instance_variable_get(:@bodies)
      bodies["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.macos.spdx.json"] = outfit_sbom(OUTFIT_NEW_REVISION, bundler: "4.1.3")
      bodies["#{OUTFIT}/v0.1.1/SHA256SUMS"] += "#{'1a' * 32}  ruby-4.1.0-dev.macos.spdx.json\n#{'1b' * 32}  ruby-4.1.0-dev.macos.tar.gz\n"
      move = PinMove.new(root, outfit_entries, answers)
      error = assert_raises(PinMove::Error) { move.call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_includes error.message, "name more than one version of Bundler: #{OUTFIT_NEW_BUNDLER}, 4.1.3"
      assert_empty move.texts.keys - ["runtime/sources.yml"], "no page was read for a move that failed"
    end
  end

  def test_a_release_whose_sbom_lists_no_bundler_moves_nothing
    answers = outfit_answers("0.1.1")
    answers.instance_variable_get(:@bodies)["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.spdx.json"] =
      JSON.generate("packages" => [{ "name" => "Ruby, with the third-party code", "versionInfo" => "4.1.0-dev (#{OUTFIT_NEW_REVISION})" }])
    checkout({ "runtime/sources.yml" => outfit_sources }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      error = assert_raises(PinMove::Error) { PinMove.new(root, outfit_entries, answers).call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_includes error.message, "lists 0 versions of Bundler, not one"
    end
  end

  def test_a_pin_that_records_no_bundler_moves_nothing
    checkout({ "runtime/sources.yml" => outfit_sources.sub("  bundler: #{OUTFIT_OLD_BUNDLER}\n", "") }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      error = assert_raises(PinMove::Error) { PinMove.new(root, outfit_entries, outfit_answers("0.1.1")).call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_equal "runtime/sources.yml's outfit-ruby-source records no bundler", error.message
    end
  end

  def test_a_release_built_from_the_revision_the_pin_holds_leaves_its_archive_and_downloads_nothing
    checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_PAGES, OUTFIT_MISE, OUTFIT_LOCK)) do |root|
      answers = outfit_answers("0.1.1", revision: OUTFIT_OLD_REVISION, build_tools: [OUTFIT_OLD_BUILD_TOOLS], bundler: OUTFIT_OLD_BUNDLER)
      move = PinMove.new(root, outfit_entries, answers)
      move.call(finding("outfit", "0.1.0", "0.1.1"))
      moved = YAML.safe_load(move.read("runtime/sources.yml")).fetch("outfit-ruby-source")

      assert_equal ["0.1.1", OUTFIT_OLD_REVISION, "d5" * 32], moved.values_at("version", "revision", "sha256")
      assert_empty answers.downloaded
    end
  end

  def test_a_release_whose_sboms_name_two_revisions_moves_nothing
    sources = outfit_sources.sub("    android:", "    arm64-darwin:\n      default:\n        sbom:\n          url: #{OUTFIT}/v0.1.0/ruby-4.1.0-dev.macos.spdx.json\n          sha256: #{'c1' * 32}\n    android:")
    checkout({ "runtime/sources.yml" => sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_MISE)) do |root|
      answers = outfit_answers("0.1.1")
      bodies = answers.instance_variable_get(:@bodies)
      bodies["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.macos.spdx.json"] = outfit_sbom("cccccccccc")
      bodies["#{OUTFIT}/v0.1.1/SHA256SUMS"] += "#{'1a' * 32}  ruby-4.1.0-dev.macos.spdx.json\n#{'1b' * 32}  ruby-4.1.0-dev.macos.tar.gz\n"
      error = assert_raises(PinMove::Error) { PinMove.new(root, outfit_entries, answers).call(finding("outfit", "0.1.0", "0.1.1")) }

      assert_includes error.message, "name more than one revision of Ruby: #{OUTFIT_NEW_REVISION}, cccccccccc"
    end
  end

  def test_an_sbom_that_names_no_package_for_ruby_moves_nothing
    answers = outfit_answers("0.1.1")
    answers.instance_variable_get(:@bodies)["#{OUTFIT}/v0.1.1/ruby-4.1.0-dev.x86_64_linux.spdx.json"] = JSON.generate("packages" => [])
    error = assert_raises(PinMove::Error) do
      checkout({ "runtime/sources.yml" => outfit_sources, "CHANGELOG.md" => CHANGELOG }.merge(OUTFIT_MISE)) do |root|
        PinMove.new(root, outfit_entries, answers).call(finding("outfit", "0.1.0", "0.1.1"))
      end
    end

    assert_includes error.message, "names 0 revisions of Ruby, not one"
  end

  def test_a_held_upstream_is_refused_with_its_reason
    checkout do |root|
      move = mover(root, Answers.new({}))
      error = assert_raises(PinMove::Error) { move.call(finding("appimage-runtime", "20260101", "20260201")) }

      assert_match(/\Aappimage-runtime is held: Fledge builds the runtime from a release's source/, error.message)
      assert_includes move.movable, "libffi"
      refute_includes move.movable, "appimage-runtime"
    end
  end

  def test_a_second_move_before_a_release_keeps_the_version_the_changelog_moved_from
    checkout("lib/fledge/mobile_project/android.rb" => "AGP = \"9.4.1\"\n") do |root|
      move = mover(root, Answers.new({}))
      move.call(finding("agp", "9.4.1", "9.5.0"))
      move.call(finding("agp", "9.5.0", "9.5.2"))

      assert_equal 1, move.read("CHANGELOG.md").scan("Android Gradle plugin").size
      assert_includes move.read("CHANGELOG.md"), "- Android Gradle plugin 9.5.2, from 9.4.1.\n"
    end
  end

  # The Pin-moved trailer names the upstream and the release, for the
  # hold a revert of the move calls for (tasks/pin_hold.rb).
  def test_the_commit_message_names_the_move_and_ends_with_its_trailer
    checkout do |root|
      message = mover(root, Answers.new({})).message(finding("ca-certificates", "2026-03-19", "2026-11-05"))

      assert_equal "chore: move Mozilla's CA certificates to 2026-11-05", message.lines.first.chomp
      assert_includes message.tr("\n", " "), "Mozilla's CA certificates behind upstream, at 2026-03-19,"
      assert(message.lines.all? { |line| line.chomp.size <= 72 }, message)
      assert_match(/\n\nPin-moved: ca-certificates 2026-11-05\n\z/, message)
    end
  end

  HELD = <<~YAML
    watched: {}

    reverted:
      libffi: {version: "3.8.0", run: "https://github.com/setdef/Fledge/actions/runs/1"}
      zlib: {version: "1.3.3", run: "https://github.com/setdef/Fledge/actions/runs/2"}
  YAML

  # A newer release than the one a reverted move took the pin to may
  # hold the fix, and its move clears the hold.
  def test_a_move_past_the_release_a_reverted_move_took_the_pin_to_clears_its_hold
    checkout("runtime/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.0" }))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes changed.keys, "runtime/upstreams.yml"
      assert_equal %w[zlib], PinHold.listed(move.read("runtime/upstreams.yml")).keys
    end
  end

  def test_a_move_to_the_release_a_reverted_move_took_the_pin_to_is_refused
    checkout("runtime/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.1" }))

      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }
      assert_match(/was reverted/, error.message)
    end
  end

  def test_the_move_gives_each_upstream_its_hold_from_the_reverted_list
    checkout("runtime/sources.yml" => File.read(File.join(ROOT, "runtime/sources.yml")), "runtime/upstreams.yml" => "#{File.read(File.join(ROOT, 'runtime/upstreams.yml')).sub(/^reverted:.*\z/m, '')}#{HELD[/^reverted:.*\z/m]}") do |root|
      move = PinMove.load(root, Answers.new({}))

      assert_match(/was reverted/, assert_raises(PinMove::Error) { move.call(finding("zlib", "1.3.2", "1.3.3")) }.message)
    end
  end

  # Whether the move never moves the upstream +entry+: one held for a
  # person.
  def held?(entry) = entry["hold"]

  # Each part of the move of each upstream the move may move, as its
  # name, its entry, the version its pin holds today, and that version as
  # the license map names it: the version the watch compares, and the
  # release name of an upstream with release, with that release's
  # licenses and also.
  def movable_parts
    watch = PinWatch.load(ROOT)
    PinWatch.watched(entries, watch.sources).reject { |_, entry| held?(entry) }.flat_map do |name, entry|
      upstream = watch.upstreams.find { |candidate| candidate.name == name }
      current = watch.current(upstream)
      parts = [[name, entry, current, upstream.released(current)]]
      if (release = entry["release"])
        named = upstream.with(field: release.fetch("field"), current: nil)
        name_of_release = watch.current(named)
        parts << [name, entry.except("licenses", "also").merge(release.slice("licenses", "also")), name_of_release, name_of_release]
      end
      parts
    end
  end

  # What the move needs of this checkout holds for every upstream it may
  # move: each licenses entry names the pin's version, and each pattern
  # of each other file captures it.
  def test_every_movable_pin_is_named_where_the_move_will_look
    licenses = File.read(File.join(ROOT, "runtime/licenses.yml")).split(/(?=^  - id: )/)
    movable_parts.each do |_, entry, version, licensed|
      entry.fetch("licenses", []).each do |id|
        assert licenses.any? { |text| text.start_with?("  - id: #{id}\n") && text.include?(licensed) }, "runtime/licenses.yml's #{id} names no #{licensed}"
      end
      entry.fetch("also", {}).each do |path, patterns|
        text = File.read(File.join(ROOT, path))
        patterns.each { |pattern| assert_equal version, text[Regexp.new(pattern), :version], "#{path}: #{pattern}" }
      end
    end
  end

  # Where a line may name a pin's version beside the input's name: the
  # files of pins (Pins::FILES) and the license map, which the move
  # rewrites; the record of what changed; and the SHA-256s of what Gradle
  # fetched, which name the versions it resolved, and which a move of the
  # Android Gradle plugin or of Gradle regenerates
  # (tasks/gradle_dependencies.rb). The design document of the project's
  # tools names the releases its measurements and options were read at,
  # which a move leaves true. ADR 113 names Fledge's 1.0.0 beside
  # Outfit, whose release has that version too.
  RECORDS = Pins::FILES + %w[
    CHANGELOG.md
    docs/contributors/adr/113.md
    docs/contributors/design/project-tools.md
    runtime/licenses.yml
    docs/reference/licensing.md
    runtime/mobile/android/gradle/verification-metadata.xml
    runtime/mobile/android-app-verification-metadata.xml
    test/fixtures/pin_watch
    test/pin_watch_test.rb
    test/pin_move_test.rb
].freeze

  # A line that names the version a pin holds today goes false when the
  # move moves the pin, unless the move rewrites it too: so outside the
  # files above, only a file runtime/upstreams.yml gives the move (also),
  # or says names the version as a fact about that version (named), may.
  def test_a_movable_pin_is_named_only_where_the_move_rewrites_it
    named = named_where_a_move_leaves_them(movable_parts.map { |name, entry, version| [name, entry, version] })

    assert_empty named, "a movable pin's version is named where a move leaves it"
  end

  # That test reads the tree it runs in, and a move runs it on the tree
  # it moved, where the pin holds the new version. A file that names
  # that version for another purpose, by chance (mise.toml's LLVM,
  # for bindgen's libclang, when llvm-readobj moved to that release, and
  # a design document's table of zlib's newest release, when zlib's pin
  # moved to it), failed the move's proof, with no person there to list
  # it. So such files are listed, and this holds the two versions that
  # failed. A release of Ruby is cited all over the checkout, so no list
  # could hold the lines that name one (releases_cited).
  def test_a_pin_may_move_to_a_version_the_checkout_names_for_itself
    entries = YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched")
    parts = { "llvm-readobj" => "23.1.6", "zlib" => "1.4", "ruby" => "4.1.0", "outfit" => "1.0.0" }.map { |name, version| [name, entries.fetch(name), version] }

    assert_empty named_where_a_move_leaves_them(parts)
  end

  # The lines outside the files a move rewrites that name the version of
  # a part beside one of the names of its pin, for each of +parts+ (a
  # pin's name, its entry in upstreams.yml, and a version). One git grep
  # reads the tree for every version at once, since each takes the
  # tree's whole text to search.
  def named_where_a_move_leaves_them(parts)
    parts = parts.reject { |_, entry, version| entry["releases_cited"] && !Gem::Version.new(version.tr("-", ".")).prerelease? }
    excluded = RECORDS.map { |path| ":!#{path}" }
    versions = parts.map { |_, _, version| version }.uniq.flat_map { |version| ["-e", version] }
    found = IO.popen(["git", "-C", ROOT, "grep", "-n", "-I", "-w", "-F", *versions, "--", ".", *excluded], &:read).lines
    parts.flat_map do |name, entry, version|
      words = Array(entry["names"] || name).map(&:downcase)
      left = entry.fetch("also", {}).keys + entry.fetch("named", [])
      whole = /(?<!\w)#{Regexp.escape(version)}(?!\w)/
      found.select do |line|
        path, _number, text = line.split(":", 3)
        !left.include?(path) && text.match?(whole) && words.any? { |word| line.downcase.include?(word) }
      end.map { |line| "#{name} #{version}: #{line[0, 150]}" }
    end
  end

  def test_the_fetch_hashes_a_download_without_keeping_it
    server = LoopbackServer.new("/file" => [200, {}, "bytes of a release"])

    assert_equal Digest::SHA256.hexdigest("bytes of a release"), PinWatch::Fetch.new(timeout: 5).sha256(server.url("/file"))
  ensure
    server&.stop
  end
end
