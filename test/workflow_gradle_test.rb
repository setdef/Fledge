# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# Maven Central refuses some of GitHub's runners for minutes at a time
# (issues 27 and 280), so no check asks it for anything: a leg of ci.yml
# that runs Gradle restores what trunk fetched once (tasks/gradle_dependencies.rb)
# and builds offline against it; ruby-spec.yml's gradle-dependencies job
# uploads the set to its run, and its jobs that run Gradle download that.
# installed.yml builds the
# template of a tag, whose dependencies those are not, so its jobs fetch
# their own, and make Gradle patient first, with
# .github/scripts/gradle-patience.sh. No job saves Gradle's own cache,
# so none restores it.
class WorkflowGradleTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOWS = %w[installed.yml].freeze
  ACTION = "./.github/actions/gradle-dependencies"
  CHECKS = %w[ci.yml ruby-spec.yml].freeze
  SCRIPT = File.join(ROOT, ".github", "scripts", "gradle-patience.sh")
  CACHE = "~/.gradle/caches/modules-2"
  GRADLE_SCRIPT = %r{\bruby (?:checks/)?\.github/scripts/gradle\.rb }

  def test_every_job_that_runs_gradle_makes_gradle_patient_first
    refute_empty gradle_jobs, "no job runs Gradle"
    gradle_jobs.each do |name, steps|
      build = steps.index { |step| step["run"].to_s.match?(GRADLE_SCRIPT) }
      patience = steps.index { |step| step["run"].to_s.strip.end_with?(".github/scripts/gradle-patience.sh") }

      refute_nil patience, "#{name} runs Gradle and never runs gradle-patience.sh"
      assert_operator patience, :<, build, "#{name} makes Gradle patient only after it runs Gradle"
      assert steps[build]["if"] == steps[patience]["if"], "#{name} makes Gradle patient under another condition than it runs Gradle"
    end
  end

  # Nothing saves Gradle's own cache (ci.yml and ruby-spec.yml build against
  # the set gradle-dependencies.yml fetches), so a job that restored it would
  # download every module of every run, and look as though it did not.
  def test_no_job_restores_or_saves_gradles_own_cache
    jobs.each do |name, job|
      assert job.fetch("steps", []).none? { |step| step.dig("with", "path").to_s.include?(CACHE) }, "#{name} restores or saves #{CACHE}"
    end
  end

  # Some runners were answered 404 for files Maven Central holds, and a
  # build run again passes (issue 27), so a step builds with Gradle only
  # through .github/scripts/gradle.rb, which calls the one method that
  # holds the second try, and never runs a wrapper itself.
  def test_no_check_restores_gradles_cache_itself_or_makes_gradle_patient_with_repositories_it_never_asks
    CHECKS.each do |file|
      workflow(file).fetch("jobs").each do |name, job|
        steps = job.fetch("steps", [])

        assert steps.none? { |step| step.dig("with", "path").to_s.include?(CACHE) }, "#{file} #{name} restores or saves Gradle's own cache, which a check fills by asking Maven Central"
        assert steps.none? { |step| step["run"].to_s.include?("gradle-patience.sh") }, "#{file} #{name} makes Gradle patient with repositories it never asks"
      end
    end
  end

  def test_each_job_that_downloads_the_dependencies_comes_after_the_job_that_fetches_them
    users = CHECKS.flat_map { |file| workflow(file).fetch("jobs").map { |name, job| [file, name, job] } }.select { |_, _, job| job.fetch("steps", []).any? { |step| step["uses"] == ACTION } }
    # The runtime jobs share their steps, and the iOS one never runs this.
    users.reject! { |_, _, job| job.dig("strategy", "matrix", "include")&.all? { |each| each["platform"] && each["platform"] != "android" } }

    refute_empty users
    users.each do |file, name, job|
      assert_includes Array(job["needs"]), "gradle-dependencies", "#{file} #{name} downloads the dependencies without waiting for the job that fetches them"
      restore = job["steps"].index { |step| step["uses"] == ACTION }
      checkout = job["steps"].index { |step| step["uses"].to_s.start_with?("actions/checkout@") }

      assert_operator checkout, :<, restore, "#{file} #{name} uses a local action before it checks the repository out"
    end
  end

  # The jobs that run Gradle download the set under the name its job
  # uploaded it, and ruby-spec.yml names its own so that a call from
  # ci.yml's run does not upload the same name twice.
  def test_each_job_that_runs_gradle_downloads_the_artifact_that_its_runs_job_uploaded
    default = workflow("gradle-dependencies.yml").dig(true, "workflow_call", "inputs", "name", "default")
    action = YAML.safe_load_file(File.join(ROOT, ".github", "actions", "gradle-dependencies", "action.yml"))

    assert_equal default, action.dig("inputs", "name", "default")
    assert_includes action.fetch("runs").fetch("steps").first.dig("with", "name"), "inputs.name"
    ruby_spec = workflow("ruby-spec.yml").fetch("jobs")
    named = ruby_spec.fetch("gradle-dependencies").dig("with", "name")

    refute_equal default, named
    ruby_spec.each_value do |job|
      job.fetch("steps", []).select { |step| step["uses"] == ACTION }.each { |step| assert_equal named, step.dig("with", "name") }
    end
    workflow("ci.yml").fetch("jobs").each_value do |job|
      job.fetch("steps", []).select { |step| step["uses"] == ACTION }.each { |step| assert_nil step["with"] }
    end
  end

  def test_no_workflow_step_runs_a_gradle_wrapper_itself
    runs = Dir[File.join(ROOT, ".github", "workflows", "*.yml")].flat_map do |file|
      YAML.safe_load_file(file, aliases: true).fetch("jobs").values.flat_map { |job| job.fetch("steps", []).filter_map { |step| step["run"] } }
    end
    lines = runs.flat_map { |text| text.lines.map(&:strip).reject { |line| line.start_with?("#") } }

    assert_equal 2, lines.count { |line| line.match?(%r{\Aruby (?:checks/)?\.github/scripts/gradle\.rb }) }, "ci.yml's and installed.yml's Android host builds"
    assert_empty lines.grep(%r{gradlew(?:\.bat)?["']?\s+-|(?:\A|[(;&]\s*)(?:\./)?gradle(?:w|\.bat)?\s}), "a step runs Gradle without the second try"
  end

  def test_gradles_whole_wait_for_one_download_fits_in_each_gradle_jobs_time_limit
    tries = setting("max.tentatives")
    wait = (0...(tries - 1)).sum { |each| setting("initial.backoff") * (2 ** each) } / 1000

    assert_equal 630, wait
    gradle_jobs.each_key do |name|
      minutes = jobs.fetch(name)["timeout-minutes"] or next

      assert_operator wait * 2, :<=, minutes * 60, "#{name}'s #{minutes} minutes leave too little room for Gradle's #{wait} seconds of waiting"
    end
  end

  private def setting(name)
    line = File.read(SCRIPT)[/systemProp\.org\.gradle\.internal\.repository\.#{Regexp.escape(name)}=(\d+)/, 1]
    Integer(line || flunk("gradle-patience.sh sets no #{name}"))
  end

  private def workflow(file) = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", file), aliases: true)

  private def gradle_jobs
    jobs.filter_map do |name, job|
      steps = job["steps"] or next
      [name, steps] if steps.any? { |step| step["run"].to_s.match?(GRADLE_SCRIPT) }
    end.to_h
  end

  private def jobs
    @jobs ||= WORKFLOWS.to_h do |file|
      [file, YAML.safe_load_file(File.join(ROOT, ".github", "workflows", file), aliases: true).fetch("jobs")]
    end.flat_map { |file, each| each.map { |name, job| ["#{file} #{name}", job] } }.to_h
  end
end
