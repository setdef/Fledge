# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/pin_watch"

# The commit of the builder that made a release of Outfit's rubies, which
# runtime/upstreams.yml's build_tools names and a move of the pin keeps
# beside the release's files.
class PinWatchBuildToolsRevisionTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  REVISION = "5bd945b210c2e27239706ec1a83933d40c86943a"

  def rule
    PinWatch::BuildToolsRevision.from(YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).dig("watched", "outfit"))
  end

  def workflow(*revisions)
    revisions.map { |revision| "    uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{revision} # v0.19.1\n" }.join
  end

  def test_an_upstream_with_no_builder_has_no_rule
    assert_nil PinWatch::BuildToolsRevision.from({ "pins" => ["libffi"] })
  end

  def test_the_revision_is_the_commit_the_workflow_calls_the_rubies_workflow_at
    body = "    uses: setdef/Cutter/.github/workflows/version.yml@#{'1' * 40}\n#{workflow(REVISION)}" \
      "    uses: outfit-rb/build-tools/.github/workflows/ruby-issues.yml@#{'2' * 40}\n"

    assert_equal REVISION, rule.revision(body)
  end

  # v1.0.0's workflow gathers rubies that earlier runs built, and checks
  # the builder out instead of calling its rubies workflow.
  def test_a_workflow_that_checks_the_builder_out_names_the_commit_it_checks_out
    body = "        with:\n          repository: outfit-rb/build-tools\n          ref: #{REVISION}\n" \
      "    uses: outfit-rb/build-tools/.github/workflows/ruby-issues.yml@#{'2' * 40}\n"

    assert_equal REVISION, rule.revision(body)
  end

  def test_a_workflow_that_calls_it_twice_at_one_commit_names_one
    assert_equal REVISION, rule.revision(workflow(REVISION, REVISION))
  end

  def test_a_workflow_that_calls_it_at_two_commits_or_none_names_no_revision
    assert_includes assert_raises(PinWatch::Error) { rule.revision(workflow(REVISION, "c" * 40), "ci.yml") }.message,
      "ci.yml calls the builder at 2 commits, not one"
    assert_includes assert_raises(PinWatch::Error) { rule.revision("name: CI\n") }.message, "calls the builder at 0 commits"
  end

  def test_the_urls_hold_the_release_and_the_revision
    assert_equal "https://raw.githubusercontent.com/outfit-rb/builds/v0.3.1/.github/workflows/ci.yml", rule.workflow_url("0.3.1")
    assert_equal "https://github.com/outfit-rb/build-tools/archive/#{REVISION}.tar.gz", rule.archive_url(REVISION)
  end

  def test_the_pin_of_the_repository_names_the_commit_its_archive_holds
    pin = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).fetch(rule.pin)

    assert_equal rule.archive_url(pin.fetch("revision")), pin.fetch("url")
  end
end
