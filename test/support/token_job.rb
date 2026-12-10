# frozen_string_literal: true

require "yaml"

# What the tests of a workflow ask of a job that holds the release App's
# token (issue 348). No process may hold the token on a runner where code
# from the checkout or an upstream runs, so such a job runs only actions
# pinned by SHA and scripts written in the workflow, and a job on another
# runner does the rest. Include it in a test of a workflow with such a job.
module TokenJob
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

  # Fails unless every step of +job+ is an action of +actions+, pinned by
  # SHA, or a script written in the workflow that runs nothing from the
  # checkout and no tool a checkout would install.
  def assert_no_code_from_the_repository(job, actions)
    steps = job.fetch("steps")
    pinned = /\A(?:#{actions.map { |action| Regexp.escape(action) }.join('|')})@\h{40}\z/
    scripts = steps.filter_map { |each| each["run"] }

    steps.filter_map { |each| each["uses"] }.each { |uses| assert_match pinned, uses }
    refute_empty scripts
    scripts.each { |script| refute_match FROM_THE_CHECKOUT, script.gsub(/^\s*#.*$/, "") }
    assert_empty steps.filter_map { |each| each["shell"] }
  end

  # Fails when +job+ names an environment, or reads a secret or mints the
  # App's token: only the job that pushes may.
  def refute_environment_and_secret(job)
    refute job.key?("environment"), "the job runs in an environment"
    refute_match(/secrets\.|create-github-app-token/, YAML.dump(job))
  end
end
