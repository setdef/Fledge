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
  # Ruby's revision, as RUBY_REVISION prints it.
  OLD_REVISION = "b" * 40
  NEW_REVISION = "c" * 40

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
    old_ruby = cache("gems-Linux-X64-ubuntu24-20261201.1-4.0.0-#{OLD_REVISION}-x86_64-linux-#{DIGEST}", created: "2026-12-07T00:00:00Z")
    new_ruby = cache("gems-Linux-X64-ubuntu24-20261201.1-4.1.0-#{NEW_REVISION}-x86_64-linux-#{DIGEST}", created: "2026-12-07T12:00:00Z")
    new_image = cache("gems-Linux-X64-ubuntu24-20261208.1-4.1.0-#{NEW_REVISION}-x86_64-linux-#{DIGEST}")
    other_image = cache("gems-Linux-X64-ubuntu26-20261208.1-4.1.0-#{NEW_REVISION}-x86_64-linux-#{DIGEST}", created: "2026-12-06T00:00:00Z")

    assert_equal [old_ruby, new_ruby], StaleCaches.stale([old_ruby, new_ruby, new_image, other_image])
  end

  # A Windows bundle names no image (issue 307, requirement 19), so its
  # slot is its system and processor, whatever its Ruby.
  def test_a_windows_bundle_s_slot_is_its_system_and_processor
    old_ruby = cache("gems-Windows-X64-4.0.0-#{OLD_REVISION}-x64-mingw-ucrt-#{DIGEST}", created: "2026-12-07T00:00:00Z")
    new_ruby = cache("gems-Windows-X64-4.1.0-#{NEW_REVISION}-x64-mingw-ucrt-#{DIGEST}")
    arm = cache("gems-Windows-ARM64-4.1.0-#{NEW_REVISION}-aarch64-mingw-ucrt-#{DIGEST}", created: "2026-12-06T00:00:00Z")

    assert_equal [old_ruby], StaleCaches.stale([old_ruby, new_ruby, arm])
  end

  # A Windows bundle's key once named the runner's image (requirement
  # 19 dropped it), so an entry of that shape is one no step writes, and
  # is stale though it is the newest of its slot.
  def test_a_windows_bundle_that_names_an_image_is_stale_though_no_newer_one_exists
    arm = cache("gems-Windows-ARM64-win11-vs2026-20261201.1-4.1.0-#{NEW_REVISION}-aarch64-mingw-ucrt-#{DIGEST}")
    x64 = cache("gems-Windows-X64-win25-vs2026-20261201.1-4.1.0-#{NEW_REVISION}-x64-mingw-ucrt-#{DIGEST}")

    assert_equal [arm, x64], StaleCaches.stale([arm, x64])
  end

  # setup-ruby v1.349.0, which every workflow pins, caches only a bundle
  # (bundler.js) and only when a step asks for bundler-cache, which none
  # does; it keeps MSYS2's packages nowhere.
  def test_an_msys2_package_entry_is_stale
    packages = cache("msys2-pkgs-#{DIGEST}")

    assert_equal [packages], StaleCaches.stale([packages])
  end

  def test_a_bundle_whose_key_has_no_ruby_revision_is_stale
    short = cache("gems-Linux-X64-ubuntu24-20261208.1-4.1.0-def-x86_64-linux-#{DIGEST}")

    assert_equal [short], StaleCaches.stale([short])
  end

  def test_a_gradle_set_of_another_shape_is_stale
    live = cache("gradle-dependencies-Linux-agp-8.1.0-gradle-8.2.0-#{DIGEST}")
    old = cache("gradle-dependencies-Linux-#{DIGEST}", created: "2026-12-09T00:00:00Z")

    assert_equal [old], StaleCaches.stale([live, old])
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

  # A step that saves under a key no family matches would see its entries
  # deleted by the next prune, so each key a workflow writes is filled in
  # with the values its expressions take, and a family has to match it.
  def test_every_key_a_workflow_saves_is_one_a_family_matches
    keys = saved_keys

    refute_empty keys
    keys.each do |where, template, systems|
      assert StaleCaches::FAMILIES.keys.any? { |family| template.start_with?(family) }, "#{where} saves under #{template}, which no family of StaleCaches starts"
      systems.product(CIPlan::LEGS.keys).each do |system, leg|
        key = filled(template, system:, leg:)
        assert StaleCaches.slot(key), "#{where} saves under #{key} (from #{template}), which no family of StaleCaches matches"
      end
    end
  end

  # What each expression of a key takes where a step writes it.
  private def filled(template, system:, leg:)
    template.gsub(/\$\{\{\s*(.*?)\s*\}\}|\$pins/) do
      case Regexp.last_match(1) || "$pins"
      when "runner.os" then system
      when "runner.arch" then "X64"
      when "matrix.leg" then leg
      when "matrix.platform" then "x86_64-linux"
      when "steps.paths.outputs.image" then "ubuntu24-20261129.29.1"
      when "steps.paths.outputs.ruby" then "4.1.0-#{NEW_REVISION}-x86_64-linux"
      when "steps.downloads-key.outputs.files", "steps.rubies-key.outputs.files", /\AhashFiles\(/ then DIGEST
      when "steps.xcode.outputs.version" then "26.5"
      when "steps.gradle-key.outputs.agp" then "8.1.0"
      when "$pins" then "agp-8.1.0-gradle-8.2.0"
      else flunk "#{template} has an expression, #{Regexp.last_match(0)}, that this test fills in with nothing"
      end
    end
  end

  # Each literal key of a cache step, and each key a step writes as its
  # output (key=...), in every workflow and action, with the systems the
  # step runs on.
  private def saved_keys
    files = Dir.glob(".github/{workflows,actions}/**/*.yml", base: ROOT)
    files.flat_map do |file|
      document = YAML.load_file(File.join(ROOT, file), aliases: true)
      places = document.fetch("jobs", {}).values.map { |job| [job["runs-on"].to_s, job.fetch("steps", [])] } + [["", document.dig("runs", "steps").to_a]]
      places.flat_map do |runs_on, steps|
        steps.flat_map do |step|
          written = step.fetch("run", "").scan(/echo "key=(.*?)" >>/).flatten
          literal = step["uses"].to_s.start_with?("actions/cache") ? [step.dig("with", "key").to_s] : []
          (written + literal).reject { |key| key.start_with?("${{") }.map { |key| [file, key, systems(runs_on, step["if"].to_s)] }
        end
      end
    end
  end

  # The systems a step runs on: the one its job's runner says, or the
  # one its condition names, else any.
  private def systems(runs_on, condition)
    return %w[Linux macOS] if condition.include?("!= 'Windows'")
    return %w[Windows] if condition.include?("== 'Windows'") || runs_on.include?("windows")
    return %w[Linux] if runs_on.include?("ubuntu")

    %w[Linux macOS Windows]
  end
end
