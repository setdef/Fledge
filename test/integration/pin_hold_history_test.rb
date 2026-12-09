# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require_relative "../../tasks/pin_hold"

# The reverted moves PinHold reads from a real git history: reverts as
# Cutter's build cop writes them, of moves as the pin watch commits them,
# a revert a person made, and reverts of commits that moved no pin.
class PinHoldHistoryTest < Minitest::Test
  GIT_ENV = {
    "GIT_CONFIG_GLOBAL" => File::NULL,
    "GIT_CONFIG_SYSTEM" => File::NULL,
    "GIT_AUTHOR_NAME" => "t",
    "GIT_AUTHOR_EMAIL" => "t@example.com",
    "GIT_COMMITTER_NAME" => "t",
    "GIT_COMMITTER_EMAIL" => "t@example.com",
  }.freeze

  RUN = "https://github.com/setdef/Fledge/actions/runs/7"

  def setup
    @dir = Dir.mktmpdir("pin-hold")
    git("init", "--quiet", "--initial-branch=trunk")
    commit("base", "base\n")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # Cutter's revert links the red run after its failed jobs, or says CI
  # never started there (Cutter's lib/cutter/build_cop/revert_message.rb).
  def test_reads_each_reverted_move_newest_first_with_the_run_its_revert_links
    ffi = commit("chore: move libffi to 3.7.1\n\nPin-moved: libffi 3.7.1\nProvenance: requested", "ffi\n")
    feature = commit("feat: something", "feature\n")
    by_cop = revert(ffi, "Failed jobs, in #{RUN}:\n\n- Check (x64 Windows)\n- Licensing page is current")
    revert(feature, "Failed jobs, in #{RUN}:\n\n- Check (x64 Windows)")
    yaml = commit("chore: move libyaml to 0.2.6\n\nPin-moved: libyaml 0.2.6", "yaml\n")
    unstarted = revert(yaml, "CI never started, in #{RUN}8.")
    zlib = commit("chore: move zlib to 1.3.3\n\nPin-moved: zlib 1.3.3", "zlib\n")
    by_person = revert(zlib, "Its run, #{RUN}9, failed on Windows.")

    reverts = PinHold.reverts(@dir, "HEAD")

    assert_equal [
      PinHold::Revert.new(name: "zlib", version: "1.3.3", run: nil, revert: by_person),
      PinHold::Revert.new(name: "libyaml", version: "0.2.6", run: "#{RUN}8", revert: unstarted),
      PinHold::Revert.new(name: "libffi", version: "3.7.1", run: RUN, revert: by_cop),
], reverts
  end

  def test_a_history_with_no_revert_has_no_reverted_move
    commit("chore: move libffi to 3.7.1\n\nPin-moved: libffi 3.7.1", "ffi\n")

    assert_empty PinHold.reverts(@dir, "HEAD")
  end

  private def commit(message, text)
    File.write(File.join(@dir, "#{text.strip}.txt"), text)
    git("add", "--all")
    git("commit", "--quiet", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  private def revert(sha, after = nil)
    git("revert", "--no-edit", "--no-commit", sha)
    message = "revert: it\n\nThis reverts commit #{sha}.#{"\n\n#{after}" if after}"
    git("commit", "--quiet", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  private def git(*args)
    out, status = Open3.capture2e(GIT_ENV, "git", *args, chdir: @dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out
  end
end
