# frozen_string_literal: true

require_relative "test_helper"
require "rake"
require_relative "../tasks/runtime_proof"
require_relative "../tasks/fast_check"

# rake runtime:prove (tasks/runtime.rake) gives the proof the files the
# change it proves touches, which the fast check reads from the base that
# bin/check --runtime BASE is given, so that the proof and the fast check
# judge one change. Each test defines the task in a new Rake application,
# and stands in for the proof and the fast check so that it runs neither.
class RuntimeTaskTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Runs the block with +klass.new+ taking each call's keywords to +log+
  # and returning +made+.
  def standing_in(klass, log, made)
    klass.define_singleton_method(:new) { |**given| made.tap { log << given } }
    yield
  ensure
    klass.singleton_class.remove_method(:new)
  end

  # What the task gives FastCheck.new and RuntimeProof.new, as
  # [the fast check's arguments, the proof's arguments], when invoked
  # with the +arguments+ array in a job of GitHub Actions or not.
  def prove(arguments, actions: nil, fast: Struct.new(:changed_and_untracked).new(%w[lib/fledge.rb]))
    saved = ENV.fetch("GITHUB_ACTIONS", nil)
    ENV["GITHUB_ACTIONS"] = actions
    checked = []
    proved = []
    Rake.with_application(Rake::Application.new) do
      load File.join(ROOT, "tasks", "runtime.rake")
      standing_in(FastCheck, checked, fast) do
        standing_in(RuntimeProof, proved, Struct.new(:call).new(nil)) { Rake::Task["runtime:prove"].invoke(*arguments) }
      end
    end
    [checked, proved]
  ensure
    ENV["GITHUB_ACTIONS"] = saved
  end

  def test_the_proof_reads_the_files_changed_since_the_base_bin_check_was_given
    checked, proved = prove(%w[x86_64-linux origin/main])

    assert_equal [{ root: ROOT, base: "origin/main" }], checked
    assert_equal [{ platform: "x86_64-linux", changed: %w[lib/fledge.rb] }], proved
  end

  def test_with_no_base_the_fast_check_chooses_its_own
    checked, proved = prove(%w[android])

    assert_equal [{ root: ROOT, base: nil }], checked
    assert_equal [{ platform: "android", changed: %w[lib/fledge.rb] }], proved
  end

  def test_with_no_platform_the_proof_takes_this_computers
    checked, proved = prove([nil, "origin/main"])

    assert_equal [{ root: ROOT, base: "origin/main" }], checked
    assert_equal [{ changed: %w[lib/fledge.rb] }], proved
  end

  def test_a_job_of_github_actions_proves_every_check
    checked, proved = prove(%w[x86_64-linux], actions: "true")

    assert_empty checked
    assert_equal [{ platform: "x86_64-linux", changed: nil }], proved
  end

  # A checkout with no base to read gives bin/check's own message, not a
  # backtrace, when the proof is run alone.
  def test_with_no_base_known_the_proof_stops_with_the_fast_checks_message
    unknown = Object.new
    unknown.define_singleton_method(:changed_and_untracked) { raise FastCheck::Error, "no base to check the commits since" }
    _out, err = capture_io do
      assert_raises(SystemExit) { prove(%w[android], fast: unknown) }
    end

    assert_includes err, "no base to check the commits since"
  end
end
