# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# pin-watch.yml's two jobs. A push made with the run's own token doesn't
# start a run of ci.yml (issue 348), so the moves are pushed with a token
# of the release App. No process may hold that token on a runner where
# code from the checkout or an upstream runs, so the watch, which runs the
# tasks, the gate, and the tools mise installs, hands its moves on as an
# artifact, and a job on a runner of its own pushes them, with inline
# scripts of git and actions pinned by SHA alone.
class WorkflowPinWatchTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  # The actions the push job may run, each pinned by SHA.
  PUSH_ACTIONS = %w[actions/checkout actions/download-artifact actions/create-github-app-token].freeze

  def test_the_watch_job_names_no_environment_and_reads_no_secret
    watch = job("watch")

    refute watch.key?("environment"), "the watch job runs in an environment"
    refute_match(/secrets\.|create-github-app-token/, YAML.dump(watch))
  end

  def test_the_push_job_runs_after_the_watch_on_a_runner_of_its_own_in_the_environment_that_holds_the_apps_key
    push = job("push")

    assert_equal "watch", push.fetch("needs")
    assert_equal "ubuntu-24.04", push.fetch("runs-on")
    assert_equal "release", push.fetch("environment")
    assert_equal({ "contents" => "read" }, push.fetch("permissions"))
  end

  # The watch fails when a person is needed, and its other moves are
  # pushed all the same.
  def test_the_push_job_runs_when_the_watch_handed_moves_on_even_if_it_failed
    assert_equal "${{ !cancelled() && needs.watch.outputs.moved == 'true' }}", job("push").fetch("if")
    assert_equal "${{ steps.moves.outputs.moved }}", job("watch").dig("outputs", "moved")
    assert_equal "${{ !cancelled() }}", step("watch", "moves").fetch("if")
  end

  # What would run code from the checkout or a tool it installs: Ruby,
  # Bundler (not git bundle, nor a file named .bundle), rake, mise, a
  # shell or source given a file, and a path into the checkout.
  FROM_THE_CHECKOUT = %r{
    \b(?:ruby|rake|mise|bash|sh|source)\b
    | (?<!git\ )(?<![.\w/-])bundle\b
    | (?:\A|[\s;&|(])\.{1,2}/
    | (?:\A|[;&|]\s*)\.\s
    | \b(?:bin|tasks|script)/
    | \.github/
  }x

  # Every step of the push job is an action from PUSH_ACTIONS, pinned by
  # SHA, or a script written in the workflow that runs nothing from the
  # checkout and no tool a checkout would install.
  def test_the_push_job_runs_no_code_from_the_repository_or_an_upstream
    steps = job("push").fetch("steps")
    pinned = /\A(?:#{PUSH_ACTIONS.map { |action| Regexp.escape(action) }.join('|')})@\h{40}\z/
    scripts = steps.filter_map { |each| each["run"] }

    steps.filter_map { |each| each["uses"] }.each { |uses| assert_match pinned, uses }
    refute_empty scripts
    scripts.each { |script| refute_match FROM_THE_CHECKOUT, script.gsub(/^\s*#.*$/, "") }
    assert_empty steps.filter_map { |each| each["shell"] }
  end

  def test_the_check_of_the_push_jobs_scripts_finds_code_from_the_checkout
    ["ruby tasks/setup.rb", "bundle exec rake", "mise x -- git push", ".github/scripts/pin-push.sh", "bash x.sh", ". ./env"].each do |script|
      assert_match FROM_THE_CHECKOUT, script
    end
    refute_match FROM_THE_CHECKOUT, %(git bundle verify --quiet "$MOVES/moves.bundle"\ngit push "$remote" "$moves:refs/heads/trunk")
  end

  def test_the_push_job_keeps_no_credentials_from_its_checkout_of_trunk
    checkout = job("push").fetch("steps").find { |each| each["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal({ "ref" => "trunk", "fetch-depth" => 0, "persist-credentials" => false }, checkout.fetch("with"))
  end

  # The token comes from the App cut.yml pushes a tag with, and may write
  # contents alone: no move changes a workflow (test/pin_move_test.rb).
  def test_the_token_comes_from_the_app_cut_uses_and_may_only_write_contents
    mint = step("push", "push-token")
    cut = YAML.safe_load_file(File.join(WORKFLOWS, "cut.yml"), aliases: true).dig("jobs", "cut", "steps").find { |s| s["id"] == "tag-token" }

    assert_equal cut.fetch("uses"), mint.fetch("uses")
    assert_equal cut.dig("with", "app-id"), mint.dig("with", "app-id")
    assert_equal cut.dig("with", "private-key"), mint.dig("with", "private-key")
    assert_equal({ "permission-contents" => "write" }, mint.fetch("with").except("app-id", "private-key"))
  end

  # The token reaches the push alone, after the moves are taken from the
  # bundle and checked.
  def test_the_push_gets_the_token_and_no_other_step_does
    steps = job("push").fetch("steps")
    given = steps.select { |each| YAML.dump(each).include?("steps.push-token.outputs.token") }

    assert_equal [step("push", "push")], given
    assert_equal "${{ steps.push-token.outputs.token }}", step("push", "push").dig("env", "PUSH_TOKEN")
    assert_operator steps.index(step("push", "take")), :<, steps.index(step("push", "push-token"))
    assert_equal steps.last, step("push", "push")
  end

  private def job(name)
    YAML.safe_load_file(File.join(WORKFLOWS, "pin-watch.yml"), aliases: true).dig("jobs", name) || flunk("no job #{name}")
  end

  private def step(job, id)
    job(job).fetch("steps").find { |each| each["id"] == id } || flunk("no step #{id} in #{job}")
  end
end
