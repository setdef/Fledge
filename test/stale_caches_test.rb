# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/stale_caches"
require "yaml"

# Which of the repository's Actions caches no step reads any more
# (tasks/stale_caches.rb), and that every key a workflow saves under is
# one it knows.
class StaleCachesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  TRUNK = "refs/heads/trunk"
  DIGEST = "a" * 64

  # Lists the caches it holds and records each delete.
  class GitHub
    attr_reader :deleted

    def initialize(caches) = (@caches = caches) && (@deleted = [])

    def all(path, key)
      raise ArgumentError, path unless path == "actions/caches" && key == "actions_caches"

      @caches
    end

    def delete(path) = @deleted << path
  end

  def cache(key, created: "2026-12-08T08:00:00Z", ref: TRUNK, id: key.hash)
    { "id" => id, "key" => key, "ref" => ref, "created_at" => created, "size_in_bytes" => 1 }
  end

  def test_an_entry_no_step_writes_is_stale
    caches = [cache("lota-pop-x86_64-linux-#{DIGEST}"), cache("built-rubies-x86_64-linux-files-#{DIGEST}"), cache("sdl3-ios-#{DIGEST}")]

    assert_equal caches, StaleCaches.stale(caches)
  end

  def test_only_the_newest_entry_of_a_step_on_a_platform_and_branch_stays
    old = cache("downloads-linux-x64-files-#{'b' * 64}", created: "2026-12-08T07:00:00Z")
    new = cache("downloads-linux-x64-files-#{DIGEST}", created: "2026-12-08T09:00:00Z")
    other_leg = cache("downloads-macos-files-#{'c' * 64}", created: "2026-12-08T06:00:00Z")
    pull_request = cache("downloads-linux-x64-files-#{'d' * 64}", created: "2026-12-08T06:00:00Z", ref: "refs/pull/1/merge")

    assert_equal [old], StaleCaches.stale([old, new, other_leg, pull_request])
  end

  def test_a_bundle_s_slot_is_its_system_processor_and_image
    old_ruby = cache("gems-Linux-X64-ubuntu24-20261201.1-4.0.0-abc-x86_64-linux-#{DIGEST}", created: "2026-12-07T00:00:00Z")
    new_ruby = cache("gems-Linux-X64-ubuntu24-20261201.1-4.1.0-def-x86_64-linux-#{DIGEST}", created: "2026-12-07T12:00:00Z")
    new_image = cache("gems-Linux-X64-ubuntu24-20261208.1-4.1.0-def-x86_64-linux-#{DIGEST}")
    other_image = cache("gems-Linux-X64-ubuntu26-20261208.1-4.1.0-def-x86_64-linux-#{DIGEST}", created: "2026-12-06T00:00:00Z")

    assert_equal [old_ruby, new_ruby], StaleCaches.stale([old_ruby, new_ruby, new_image, other_image])
  end

  # A Windows bundle names no image (issue 307, requirement 19), so its
  # slot is its system and processor, whatever its Ruby.
  def test_a_windows_bundle_s_slot_is_its_system_and_processor
    old_ruby = cache("gems-Windows-X64-4.0.0-abc-x64-mingw-ucrt-#{DIGEST}", created: "2026-12-07T00:00:00Z")
    new_ruby = cache("gems-Windows-X64-4.1.0-def-x64-mingw-ucrt-#{DIGEST}")
    arm = cache("gems-Windows-ARM64-4.1.0-def-aarch64-mingw-ucrt-#{DIGEST}", created: "2026-12-06T00:00:00Z")

    assert_equal [old_ruby], StaleCaches.stale([old_ruby, new_ruby, arm])
  end

  def test_prune_deletes_each_stale_entry_and_names_it
    github = GitHub.new([cache("lota-pop-x86_64-linux-#{DIGEST}", id: 7), cache("sdl3-ios-xcode-26.5-#{DIGEST}", id: 8)])

    assert_equal ["lota-pop-x86_64-linux-#{DIGEST} (#{TRUNK}, 1 bytes)"], StaleCaches.new(github:).prune
    assert_equal ["actions/caches/7"], github.deleted
  end

  # Entries a change to a key or the layout leaves behind go in the next
  # run of ci.yml that saves anything, not when GitHub evicts them for
  # room: a job whose token may delete caches runs the prune after the
  # legs, which save the newest entries, on every run but a pull request's.
  def test_ci_prunes_the_stale_entries_after_the_legs_on_every_run_but_a_pull_request_s
    jobs = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs")
    pruning = jobs.select { |_, job| Array(job["steps"]).any? { |step| step["run"].to_s.include?("ruby tasks/stale_caches.rb") } }

    assert_equal ["release-files"], pruning.keys
    job = pruning.fetch("release-files")

    assert_equal "write", job.dig("permissions", "actions")
    assert_equal ["check"], Array(job.fetch("needs"))
    assert_equal "github.event_name != 'pull_request'", job.fetch("if")
    step = job.fetch("steps").find { |each| each["run"].to_s.include?("ruby tasks/stale_caches.rb") }

    assert_equal "${{ github.token }}", step.dig("env", "GH_TOKEN")
  end

  # A step that saves under a key no family knows would see its entries
  # deleted by the next prune.
  def test_every_key_a_workflow_saves_under_has_a_family
    keys = saved_keys

    refute_empty keys
    keys.each do |where, key|
      prefix = key[/\A[^$]*/]
      assert StaleCaches::FAMILIES.keys.any? { |family| prefix.start_with?(family) }, "#{where} saves under #{key}, which no family of StaleCaches starts"
    end
  end

  # Each literal key of a cache step, and each key a step writes as its
  # output (key=...), in every workflow and action.
  private def saved_keys
    files = Dir.glob(".github/{workflows,actions}/**/*.yml", base: ROOT)
    files.flat_map do |file|
      steps = YAML.load_file(File.join(ROOT, file), aliases: true).then { |doc| doc.fetch("jobs", {}).values.flat_map { |job| job.fetch("steps", []) } + doc.dig("runs", "steps").to_a }
      steps.flat_map do |step|
        written = step.fetch("run", "").scan(/key=([^"\s]+)/).flatten
        literal = step["uses"].to_s.start_with?("actions/cache") ? [step.dig("with", "key").to_s] : []
        (written + literal).reject { |key| key.start_with?("${{") }.map { |key| [file, key] }
      end
    end
  end
end
