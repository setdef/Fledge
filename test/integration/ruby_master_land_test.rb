# frozen_string_literal: true

require_relative "../test_helper"
require "digest"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# .github/scripts/ruby-master-land.sh, which commits a night's snapshot
# of Ruby's master to trunk once every job of the night passed, as the
# workflow runs it: real git with a real bare origin, and the real
# tasks/ruby_snapshot.rb on the real pins. Only GitHub's releases (gh)
# and the licensing page's rake task (bundle) are stand-ins.
class RubyMasterLandTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "ruby-master-land.sh")
  DATE = "2026-12-06"
  REVISION = "abc1234567"
  TAG = "inputs-ruby-master-20261206-abc1234567"
  TARBALL = "the night's snapshot"

  # A gh whose releases are folders of files in $FAKE/releases.
  FAKE_GH = <<~SH
    #!/bin/sh
    echo "$*" >> "$FAKE/log"
    case "$1 $2" in
      "release view") [ -d "$FAKE/releases/$3" ] ;;
      "release create") tag=$3; mkdir -p "$FAKE/releases/$tag"; for last; do :; done; cp "$last" "$FAKE/releases/$tag/" ;;
      "release download") tag=$3; while [ $# -gt 0 ]; do [ "$1" = --dir ] && dir=$2; shift; done; mkdir -p "$dir"; cp "$FAKE/releases/$tag/"* "$dir/" ;;
    esac
  SH

  # A bundle whose rake task writes the licensing page, and, the first
  # time, lets another push reach origin first when $RACE names a clone.
  FAKE_BUNDLE = <<~SH
    #!/bin/sh
    echo "bundle $*" >> "$FAKE/log"
    grep -h 'version: 4.1.0dev (master' runtime/licenses.yml > docs/reference/licensing.md
    if [ -n "$RACE" ] && [ ! -e "$FAKE/raced" ]; then
      touch "$FAKE/raced"
      git -C "$RACE" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m "chore: another push"
      git -C "$RACE" push -q origin HEAD:trunk
    fi
  SH

  def setup
    @work = Dir.mktmpdir
    @fake = File.join(@work, "fake")
    FileUtils.mkdir_p(File.join(@fake, "releases"))
    { "gh" => FAKE_GH, "bundle" => FAKE_BUNDLE }.each do |name, text|
      File.write(File.join(@fake, name), text)
      File.chmod(0o755, File.join(@fake, name))
    end
    @origin = File.join(@work, "origin.git")
    git(@work, "init", "-q", "--bare", "-b", "trunk", @origin)
    @clone = File.join(@work, "clone")
    git(@work, "init", "-q", "-b", "trunk", @clone)
    git(@clone, "remote", "add", "origin", @origin)
    FileUtils.mkdir_p(%w[tasks runtime docs/reference tmp/ruby-master].map { |folder| File.join(@clone, folder) })
    FileUtils.cp(File.join(ROOT, "tasks", "ruby_snapshot.rb"), File.join(@clone, "tasks"))
    FileUtils.cp(%w[sources.yml licenses.yml].map { |name| File.join(ROOT, "runtime", name) }, File.join(@clone, "runtime"))
    File.write(File.join(@clone, "docs", "reference", "licensing.md"), "old\n")
    File.write(File.join(@clone, ".gitignore"), "/tmp/\n")
    File.write(File.join(@clone, "tmp", "ruby-master", "snapshot-master.tar.gz"), TARBALL)
    git(@clone, "add", "--all")
    git(@clone, "-c", "user.name=t", "-c", "user.email=t@example.test", "commit", "-q", "-m", "base")
    git(@clone, "push", "-q", "origin", "HEAD:trunk")
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def git(dir, *)
    output, status = Open3.capture2e("git", "-C", dir, *)
    assert status.success?, output
    output
  end

  def sha256
    Digest::SHA256.hexdigest(TARBALL)
  end

  def land(date: DATE, sha256: self.sha256, race: nil)
    env = {
      "PATH" => "#{@fake}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}",
      "FAKE" => @fake,
      "DATE" => date,
      "REVISION" => REVISION,
      "SHA256" => sha256,
      "GITHUB_REPOSITORY" => "setdef/Fledge",
      "GITHUB_STEP_SUMMARY" => File.join(@work, "summary"),
      "RACE" => race,
    }
    output, status = Open3.capture2e(env, "bash", SCRIPT, chdir: @clone)
    [status.exitstatus, output]
  end

  def trunk_file(path)
    git(@origin, "show", "trunk:#{path}")
  end

  def trunk_subjects
    git(@origin, "log", "--format=%s", "trunk").lines(chomp: true)
  end

  def log
    File.exist?(File.join(@fake, "log")) ? File.readlines(File.join(@fake, "log"), chomp: true) : []
  end

  def kept
    File.join(@fake, "releases", TAG, "snapshot-master.tar.gz")
  end

  def test_keeps_the_snapshot_and_commits_the_pins_that_name_it
    status, output = land

    assert_equal 0, status, output
    assert_equal TARBALL, File.read(kept)
    assert_equal 1, log.grep(/\Arelease create #{TAG} .*--prerelease/).size
    url = "https://github.com/setdef/Fledge/releases/download/#{TAG}/snapshot-master.tar.gz"
    pins = YAML.safe_load(trunk_file("runtime/sources.yml"))
    [%w[mobile ruby-ios], %w[mobile ruby-android], %w[musl-ruby ruby], %w[ruby-build ruby]].each do |path|
      assert_equal({ "version" => "4.1.0-dev", "url" => url, "sha256" => sha256 }, pins.dig(*path))
    end
    assert_includes trunk_file("runtime/licenses.yml"), "version: 4.1.0dev (master #{REVISION})"
    assert_includes trunk_file("docs/reference/licensing.md"), "master #{REVISION}"
    assert_equal "chore: move Ruby's master to #{DATE}, #{REVISION}", trunk_subjects.first
    assert_equal "requested", git(@origin, "log", "-1", "--format=%(trailers:key=Provenance,valueonly)", "trunk").strip
  end

  def test_a_snapshot_trunk_carries_already_lands_nothing_and_keeps_nothing_twice
    assert_equal 0, land.first
    before = trunk_subjects
    status, output = land

    assert_equal 0, status, output
    assert_includes output, "Trunk carries it already"
    assert_equal before, trunk_subjects
    assert_equal 1, log.grep(/\Arelease create /).size
  end

  def test_a_snapshot_older_than_the_one_trunk_carries_lands_nothing
    assert_equal 0, land.first
    before = trunk_subjects
    status, output = land(date: "2026-12-05")

    assert_equal 0, status, output
    assert_includes output, "later than 2026-12-05"
    assert_equal before, trunk_subjects
  end

  def test_a_tarball_other_than_the_one_the_night_tested_keeps_and_lands_nothing
    status, output = land(sha256: "0" * 64)

    assert_equal 1, status
    assert_includes output, "is not the SHA-256"
    assert_empty log.grep(/\Arelease /)
    assert_equal ["base"], trunk_subjects
  end

  def test_a_kept_copy_holding_other_bytes_is_never_overwritten
    FileUtils.mkdir_p(File.dirname(kept))
    File.write(kept, "another file")
    status, output = land

    assert_equal 1, status
    assert_includes output, "nothing is overwritten"
    assert_empty log.grep(/\Arelease create /)
    assert_equal "another file", File.read(kept)
    assert_equal ["base"], trunk_subjects
  end

  # The pins are written from the snapshot, so a push that beat this one
  # is taken in as it stands, and the move is made again on top of it.
  def test_a_push_that_beat_it_to_trunk_is_built_on
    other = File.join(@work, "other")
    git(@work, "clone", "-q", @origin, other)
    status, output = land(race: other)

    assert_equal 0, status, output
    assert_equal ["chore: move Ruby's master to #{DATE}, #{REVISION}", "chore: another push", "base"], trunk_subjects
    assert_equal 2, log.grep(/\Abundle exec rake licensing/).size
  end
end
