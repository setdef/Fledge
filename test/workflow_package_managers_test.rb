# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How ci.yml calls Cutter's workflows that put a release in setdef's
# Homebrew tap and Scoop bucket, propose it to WinGet, and push its gems
# to RubyGems.org (Cutter's docs/reference/homebrew.md, scoop.md,
# winget.md, and rubygems.md). `cutter connect` reads these jobs too: it
# keeps a deploy key or an account's token as the secret each job passes,
# in the environment each job names, and has RubyGems.org trust Cutter's
# workflow in that environment, which keeps no secret.
class WorkflowPackageManagersTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  CHANNELS = {
    "homebrew" => { "tap-key" => "${{ secrets.HOMEBREW_TAP_KEY }}" },
    "scoop" => { "bucket-key" => "${{ secrets.SCOOP_BUCKET_KEY }}" },
    "winget" => { "account-token" => "${{ secrets.WINGET_TOKEN }}" },
    "rubygems" => {},
  }.freeze

  def jobs
    @jobs ||= YAML.safe_load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs")
  end

  def test_each_job_calls_cutter_at_the_commit_that_releases
    release = jobs.fetch("release").fetch("uses")

    CHANNELS.each_key do |channel|
      assert_equal release.sub("release.yml", "#{channel}.yml"), jobs.fetch(channel).fetch("uses")
    end
  end

  def test_each_job_publishes_what_the_run_released_and_runs_in_no_other_run
    CHANNELS.each_key do |channel|
      job = jobs.fetch(channel)

      assert_includes job.fetch("needs"), "release"
      assert_equal "${{ !cancelled() && needs.release.outputs.published == 'true' }}", job.fetch("if")
      assert_equal "${{ needs.release.outputs.releases }}", job.dig("with", "releases")
    end
  end

  # The environment release is for trunk, release branches, and version
  # tags alone. GitHub makes any other environment that a job asks for and
  # that isn't there with no such rule.
  def test_each_job_keeps_its_key_in_the_environment_of_the_release
    CHANNELS.each do |channel, secrets|
      assert_equal "release", jobs.fetch(channel).dig("with", "environment")
      assert_equal secrets, jobs.fetch(channel).fetch("secrets", {}), channel
    end
  end

  # What Cutter's workflows ask for: GitHub doesn't start a run whose
  # caller grants less.
  def test_each_job_may_read_the_release_and_file_an_issue_and_nothing_more
    CHANNELS.each_key do |channel|
      token = (channel == "rubygems") ? { "id-token" => "write" } : {}

      assert_equal({ "contents" => "read", "issues" => "write" }.merge(token), jobs.fetch(channel).fetch("permissions"))
    end
  end

  # Cutter proposes nothing to WinGet without these, and Microsoft holds
  # the account to what it agreed to, and the identifier to the package.
  def test_cutter_has_the_package_and_the_account_that_proposes_it
    settings = YAML.safe_load_file(File.join(ROOT, ".config/cutter.yml"))

    assert_equal({ "package" => "setdef.Fledge", "account" => "setdef-bot" }, settings.fetch("winget"))
  end

  # From v2.11.0 on, Cutter writes no first formula or manifest of an
  # archive whose name has the version, as each runtime kit's does, and
  # pushes the gem for computers with no build only once RubyGems.org has
  # each platform's gem.
  def test_cutter_is_new_enough_to_publish_fledge
    pinned = YAML.safe_load_file(File.join(ROOT, ".config/workflow-pins.yml")).dig("setdef/Cutter", "tag")

    assert_operator Gem::Version.new(pinned.delete_prefix("v")), :>=, Gem::Version.new("2.11.0")
  end

  # ADR 114: a run holds at most one runner of each kind at once. Each of
  # these jobs takes a Linux runner, as the job that starts the
  # documentation site does, so each waits for the one before it.
  def test_the_jobs_after_the_release_run_one_at_a_time
    assert_includes jobs.fetch("scoop").fetch("needs"), "homebrew"
    assert_includes jobs.fetch("rubygems").fetch("needs"), "scoop"
    assert_includes jobs.fetch("docs").fetch("needs"), "rubygems"
  end
end
