# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "yaml"
require_relative "support/proven_runs"
require_relative "../tasks/version_commit"

# How ci.yml's Changes job tells that a run proves nothing its parent's
# run did not (tasks/version_commit.rb), which the jobs that only check
# the commit read to skip their steps.
class WorkflowProvenTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  GUARD = ProvenRuns::GUARD

  # The jobs that do work a proven run needs, apart from the ones that
  # upload the release's runtimes and examples: they read no step guard,
  # since Cutter counts a skipped job as one that didn't pass and the
  # release job needs each of them.
  KEPT = %w[changes version release-files release installed gradle-dependencies ruby-spec].freeze

  def jobs
    @jobs ||= YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs")
  end

  def changes = jobs.fetch("changes")

  # The jobs that upload what the release publishes, whose steps a proven
  # run keeps where they make it.
  def producers
    jobs.select do |_, job|
      Array(job["steps"]).any? { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name").to_s.match?(/\A(runtime|example)-/) }
    end.keys
  end

  # A job that only checks the commit does nothing on a proven run: it
  # still starts and passes, with every step skipped, on a Linux runner,
  # which leaves the Macs and Windows machines to the jobs that build.
  def test_a_job_that_only_checks_the_commit_skips_every_step_of_a_proven_run
    checks = jobs.keys - KEPT - producers

    refute_empty checks
    checks.each do |id|
      job = jobs.fetch(id)

      assert_includes Array(job["needs"]), "changes", id
      assert_match(/\A(\$\{\{ needs\.changes\.outputs\.proven == 'true' && 'ubuntu-24\.04' \|\| .+ \}\}|ubuntu-(24\.04|latest))\z/, job.fetch("runs-on"), id)
      Array(job["steps"]).each { |step| assert_match(/\A#{Regexp.escape(GUARD)}( && \(.*\))?\z/, step["if"].to_s, "#{id}: #{step['name'] || step['uses']}") }
    end
  end

  def step(id)
    changes.fetch("steps").find { |step| step["id"] == id }
  end

  CHECKOUT = "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
  MISE = "jdx/mise-action@82a612c5ab8bcda7cc5db6b7e81a8e7584c3dc6e"
  DOWNLOAD = "actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333"
  UPLOAD = "actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9"
  CACHE_RESTORE = "actions/cache/restore@55cc8345863c7cc4c66a329aec7e433d2d1c52a9"
  CACHE_SAVE = "actions/cache/save@55cc8345863c7cc4c66a329aec7e433d2d1c52a9"
  BASKET = "Build Basket for ${{ matrix.platform }}"

  # The steps of each job that makes the release's files that a proven run
  # keeps, in order: what builds, stages, and uploads them, and what that
  # needs. A step added to such a job is skipped on a proven run unless
  # it is listed here, so that listing it is a decision that the release
  # needs it. Everything else of the job only checks the commit.
  KEPT_STEPS = {
    /\Abuild-(?!pop-|musl)/ => [
      CHECKOUT,
      MISE,
      "Give Windows' Ruby the rest of setup-ruby's environment",
      DOWNLOAD,
      "Install Fledge's gems",
      "Install mksquashfs",
      "Build hello, the parity, console, and HTTPS probes, my_cool_app, windowed_app, programs, Drop, markdown_to_html, lectern, and native_app for ${{ matrix.platform }}",
      BASKET,
      BASKET,
      BASKET,
      "Build the LibUI probe and Focus Timer for ${{ matrix.platform }}",
      "Check that no app to upload holds Microsoft's Visual C++ runtime",
      "Stage the examples for a release",
      UPLOAD,
],
    /\Abuild-pop-/ => [
      CHECKOUT,
      MISE,
      "Give Windows' Ruby the rest of setup-ruby's environment",
      DOWNLOAD,
      "Install Fledge's gems",
      "Install mksquashfs",
      CACHE_RESTORE,
      CACHE_RESTORE,
      "Clone Lota and build its libraries",
      CACHE_SAVE,
      "Build Pop, a Lota game, for ${{ matrix.platform }}",
      CACHE_SAVE,
      "Check that no app to upload holds Microsoft's Visual C++ runtime",
      "Stage Pop for a release",
      UPLOAD,
],
    "mobile-apps-ios" => [
      CHECKOUT,
      MISE,
      "Select the pinned Xcode",
      CACHE_RESTORE,
      "Install XcodeGen",
      DOWNLOAD,
      DOWNLOAD,
      "Install Fledge's gems",
      "Write the examples' Xcode projects with fledge ios project",
      "Stage the examples' Xcode projects for a release",
      UPLOAD,
      "Key the downloads by the files they hold",
      CACHE_SAVE,
],
    "mobile-apps-android" => [
      CHECKOUT,
      MISE,
      "Use Java 21",
      "gradle/actions/wrapper-validation@8da46b539cd8fe6ab27ca75128919a18d757604c",
      DOWNLOAD,
      DOWNLOAD,
      "Install the pinned NDK",
      "Fetch the pinned bundletool",
      "./.github/actions/gradle-dependencies",
      "Place Bundler outside the checkout",
      CACHE_RESTORE,
      "Install the bundle",
      "Build the examples with fledge android project and Gradle, as APKs and bundles, and check each for 16 KB pages, API 36, and Play's size limit",
      "Stage the examples' APKs for a release",
      UPLOAD,
],
    "build-musl" => [CHECKOUT, "Read the pinned images", DOWNLOAD, "Build the examples in Alpine, and run my_cool_app and ffi_libc with bundle exec", UPLOAD],
  }.freeze

  # Both Android emulators' jobs build the same files, so a proven run
  # has the second skip all it does: each step it keeps names the first.
  def test_a_proven_run_makes_the_android_examples_once
    job = jobs.fetch("mobile-apps-android")

    job.fetch("steps").reject { |step| step["if"].to_s.start_with?(GUARD) }.each do |step|
      assert_includes step["if"].to_s, "matrix.target == 'google_apis'", label(step)
    end
    assert_equal %w[google_apis google_apis_ps16k], job.dig("strategy", "matrix", "target")
  end

  # ruby/spec's jobs check what a release's runtimes hold, which a proven
  # run rebuilds and the parent's run checked, so they do as the others
  # that only check do, by the input the calling run passes.
  def test_the_ruby_spec_jobs_skip_every_step_of_a_proven_run
    workflow = YAML.load_file(File.join(ROOT, ".github/workflows/ruby-spec.yml"), aliases: true)
    guard = "inputs.proven != true"

    assert_equal "${{ needs.changes.outputs.proven == 'true' }}", jobs.fetch("ruby-spec").dig("with", "proven")
    assert_equal false, workflow.dig(true, "workflow_call", "inputs", "proven", "default")
    %w[specs ios android].each do |id|
      job = workflow.fetch("jobs").fetch(id)

      assert_match(/\A\$\{\{ inputs\.proven && 'ubuntu-24\.04' \|\| .+ \}\}\z|\Aubuntu-24\.04\z/, job.fetch("runs-on"), id)
      job.fetch("steps").each { |step| assert_match(/\A#{Regexp.escape(guard)}( && \(.*\))?\z/, step["if"].to_s, "#{id}: #{label(step)}") }
    end
  end

  # The jobs that build a runtime start at once and keep every step, since
  # a runtime carries the version in its name and its notices.
  RUNTIMES = /\Aruntime/

  def label(step) = step["name"] || step["uses"].to_s.sub(/@.*/, "@")

  def test_a_job_that_makes_the_releases_files_keeps_only_the_steps_that_make_them
    KEPT_STEPS.each do |pattern, kept|
      ids = producers.grep(pattern)

      refute_empty ids
      ids.each do |id|
        job = jobs.fetch(id)
        unguarded = job.fetch("steps").reject { |step| step["if"].to_s.start_with?(GUARD) }

        assert_includes Array(job["needs"]), "changes", id
        assert_equal kept.map { |each| each.sub(/@.*/, "@") }, unguarded.map { |step| label(step) }, id
      end
    end
  end

  def test_a_job_that_builds_a_runtime_does_every_step_and_waits_for_nothing_of_the_run
    ids = producers.grep(RUNTIMES)

    refute_empty ids
    ids.each do |id|
      refute_includes Array(jobs.fetch(id)["needs"]), "changes", id
      jobs.fetch(id).fetch("steps").each { |step| refute_includes step["if"].to_s, "proven", "#{id}: #{label(step)}" }
    end
  end

  def test_the_job_outputs_what_its_step_says_and_may_read_runs
    assert_equal "${{ steps.proven.outputs.proven }}", changes.dig("outputs", "proven")
    assert_equal "read", changes.dig("permissions", "actions")
    assert_equal 2, changes.fetch("steps").first.dig("with", "fetch-depth")
  end

  # Ruby is installed only for a release commit, which is the only commit
  # the check can pass for.
  def test_ruby_is_installed_only_for_a_release_commit_and_before_the_check
    install = changes.fetch("steps").find { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }

    assert_equal "steps.kind.outputs.release == 'true'", install.fetch("if")
    assert_operator changes.fetch("steps").index(install), :<, changes.fetch("steps").index(step("proven"))
  end

  # Where a step that cannot say leaves `proven` unset, every job does all its work.
  def test_a_failure_to_tell_leaves_the_run_whole_and_fails_no_job
    install = changes.fetch("steps").find { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }

    assert install.fetch("continue-on-error")
    assert step("proven").fetch("continue-on-error")
    assert_operator step("proven").fetch("timeout-minutes"), :>, VersionCommit::WAIT / 60
  end

  EXAMPLES = %w[examples/hello examples/file_drop examples/markdown_to_html examples/lectern].freeze

  # The scripts of the Build jobs, as YAML parsed them, with a bundle and a
  # ruby that log what they are asked.
  def test_a_proven_run_builds_the_examples_a_release_carries_and_no_fixture
    proven = builds("build-x86_64-linux", /\ABuild hello, the parity/, "true")
    whole = builds("build-x86_64-linux", /\ABuild hello, the parity/, "false")

    assert_equal EXAMPLES, proven.grep(/fledge build/).map { |line| line[/-o dist (\S+)/, 1] }
    refute(proven.any? { |line| line.start_with?("ruby -e") })
    assert_includes whole.grep(/fledge build/).map { |line| line[/-o dist (\S+)/, 1] }, "test/fixtures/native_app"
    assert(whole.any? { |line| line.start_with?("ruby -e") })
    assert_equal 2, builds("build-x86_64-linux", /\ABuild the LibUI probe/, "false").size, "the probe, and Focus Timer"
    assert_equal ["bundle exec ruby -I lib exe/fledge build -o dist examples/libui_app"], builds("build-x86_64-linux", /\ABuild the LibUI probe/, "true")
  end

  def test_a_proven_run_builds_the_examples_in_alpine_and_stages_them
    proven = alpine("true")

    assert_equal EXAMPLES, proven.grep(/fledge build/).map { |line| line[/-o dist (\S+)/, 1] }
    assert_equal "bundle exec ruby tasks/release_examples.rb stage-desktop dist release-examples x86_64-linux-musl", proven.last
    assert_includes alpine("false").join("\n"), "test/fixtures/my_cool_app"
  end

  private def builds(id, name, proven)
    step = jobs.fetch(id).fetch("steps").find { |each| each["name"].to_s.match?(name) }
    run_script(step.fetch("run"), step.fetch("env", {}).merge("PROVEN" => proven, "RUNNER_TEMP" => "/tmp/fledge-runner"))
  end

  # The Alpine step writes its script and hands it to docker, which runs it
  # as the container's shell would, with the same stand-ins.
  private def alpine(proven)
    step = jobs.fetch("build-musl").fetch("steps").find { |each| each["name"].to_s.start_with?("Build the examples in Alpine") }
    Dir.mktmpdir do |dir|
      script = step.fetch("run").sub(/^\s*docker run .*\z/m, "sh \"$RUNNER_TEMP/build-apps.sh\"\n")
      run_script(script, { "PROVEN" => proven, "RUNNER_TEMP" => dir, "PLATFORM" => "x86_64-linux-musl" })
    end
  end

  # The stand-ins for +ruby+, +bundle+, and +git+ that log what they are
  # asked to $STUB_LOG, and for .github/scripts/alpine-packages.sh, made
  # once for all the tests, since a new executable is slow to start.
  def self.stand_ins
    @stand_ins ||= Dir.mktmpdir.tap do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      %w[ruby bundle git].each do |tool|
        File.write(File.join(dir, "bin", tool), "#!/bin/sh\necho \"#{tool} $*\" >> \"$STUB_LOG\"\nexit \"${STUB_EXIT:-0}\"\n")
        File.chmod(0o755, File.join(dir, "bin", tool))
      end
      File.write(File.join(dir, "alpine-packages.sh"), "#!/bin/sh\n")
      File.chmod(0o755, File.join(dir, "alpine-packages.sh"))
      Minitest.after_run { FileUtils.rm_rf(dir) }
    end
  end

  # Runs +script+ in a folder of its own with the stand-ins, and returns
  # the lines they logged.
  private def run_script(script, env)
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      FileUtils.mkdir_p(File.join(dir, ".github/scripts"))
      FileUtils.ln_s(File.join(self.class.stand_ins, "alpine-packages.sh"), File.join(dir, ".github/scripts/alpine-packages.sh"))
      %w[dist test/fixtures/my_cool_app test/fixtures/ffi_libc examples/markdown_to_html examples/lectern].each { |folder| FileUtils.mkdir_p(File.join(dir, folder)) }
      FileUtils.mkdir_p(env.fetch("RUNNER_TEMP"))
      out, status = Open3.capture2e({ "PATH" => "#{File.join(self.class.stand_ins, 'bin')}:#{ENV.fetch('PATH')}", "STUB_LOG" => log }.merge(env.transform_values(&:to_s)),
        "bash", "-e", "-o", "pipefail", "-c", script.gsub("${{ matrix.platform }}", "x86_64-linux"), chdir: dir)

      assert_predicate status, :success?, out
      File.exist?(log) ? File.readlines(log, chomp: true) : []
    end
  end

  def test_a_commit_is_proven_only_when_the_task_says_so
    assert_equal "true", output(0, release: "true")
    assert_equal "false", output(1, release: "true")
  end

  def test_a_commit_that_is_no_release_commit_asks_nothing
    assert_equal "false", output(0, release: "false")
  end

  # The step's script, as YAML parsed it, with a ruby that exits +status+
  # for the task and logs how it was asked, which must be for HEAD.
  private def output(status, release:)
    Dir.mktmpdir do |dir|
      github_output = File.join(dir, "output")
      log = File.join(dir, "log")
      out, result = Open3.capture2e({
"PATH" => "#{File.join(self.class.stand_ins, 'bin')}:#{ENV.fetch('PATH')}",
"RELEASE" => release,
"GITHUB_OUTPUT" => github_output,
"STUB_LOG" => log,
"STUB_EXIT" => status.to_s,
}, "bash", "-e", "-o", "pipefail", "-c", step("proven").fetch("run"))

      assert_predicate result, :success?, out
      assert_equal((release == "true") ? ["ruby tasks/version_commit.rb proven HEAD"] : [], File.exist?(log) ? File.readlines(log, chomp: true) : [])
      File.read(github_output)[/^proven=(.*)$/, 1]
    end
  end
end
