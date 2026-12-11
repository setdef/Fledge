# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"

# .github/scripts/pin-watch.sh, run as the workflow runs it, in a real
# clone of a real origin, with the tasks it calls replaced by files that
# do what each test says, and gh and bundle by files that write down what
# they were asked. The script pushes nothing: it hands the moves on as a
# git bundle, which a clone of trunk takes them from, as pin-watch.yml's
# push job does.
class PinWatchScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../.github/scripts/pin-watch.sh", __dir__)

  GIT_ENV = {
    "GIT_CONFIG_GLOBAL" => File::NULL,
    "GIT_CONFIG_SYSTEM" => File::NULL,
    "GIT_AUTHOR_NAME" => "t",
    "GIT_AUTHOR_EMAIL" => "t@example.com",
    "GIT_COMMITTER_NAME" => "t",
    "GIT_COMMITTER_EMAIL" => "t@example.com",
  }.freeze

  # Each task as the script calls it, doing what the files in DIR say.
  TASKS = {
    "pin_hold.rb" => <<~RUBY,
      holds = File.exist?("DIR/holds.tsv") ? File.read("DIR/holds.tsv") : ""
      File.write("runtime/upstreams.yml", "reverted: held\\n", mode: "a") unless ARGV.first == "list" || holds.empty?
      print holds
    RUBY
    "pin_watch.rb" => <<~RUBY,
      File.write(ARGV.first, File.read("DIR/report.json"))
      puts "watched"
      exit Integer(File.exist?("DIR/watch.status") ? File.read("DIR/watch.status") : "3")
    RUBY
    "pin_move.rb" => <<~RUBY,
      report, name, _, message, _, keep = ARGV
      abort "failed   \#{name}: no such release" if File.exist?("DIR/fail.move.\#{name}")
      File.write("runtime/pins.txt", "\#{name}\\n", mode: "a")
      File.write(message, "chore: move \#{name} to 2\\n\\nPin-moved: \#{name} 2\\n")
      File.write(keep, "[]")
      puts "moved    \#{name}"
    RUBY
    "pin_check.rb" => <<~RUBY,
      abort "\#{ARGV[1]}: not the file its SHA-256 names" if File.exist?("DIR/fail.check.\#{ARGV[1]}")
    RUBY
  }.freeze

  # bin/check as the script calls it, failing for a move DIR names, and
  # writing down the base it was given and what the environment held.
  CHECK = <<~RUBY
    moved = File.exist?("runtime/pins.txt") ? File.readlines("runtime/pins.txt").last.strip : "nothing"
    File.write("DIR/check.log", "\#{ARGV.join(' ')} \#{ENV.key?('GH_TOKEN') || ENV.key?('GITHUB_TOKEN') ? 'token' : 'no token'}\\n", mode: "a")
    abort "bin/check failed on \#{moved}" if File.exist?("DIR/fail.gate.\#{moved}")
  RUBY

  # bundle as the script calls it: bundle exec rake changes a file when
  # DIR says so, and the first call moves origin's trunk to the branch
  # other when DIR says to race.
  FAKE_BUNDLE = <<~SH
    #!/bin/sh
    echo "$@" >>"DIR/bundle.log"
    [ -f "DIR/race" ] && rm "DIR/race" && git --git-dir="DIR/origin.git" update-ref refs/heads/trunk refs/heads/other
    [ "$*" = "exec rake" ] && [ -f "DIR/rake.changes" ] && echo changed >>"runtime/pins.txt"
    exit 0
  SH

  FAKE_GH = <<~SH
    #!/bin/sh
    echo "$@" >>"DIR/gh.log"
    case "$*" in
    *"issue list"*) cat "DIR/issues.json" 2>/dev/null || echo "[]" ;;
    *"release view"*) exit 1 ;;
    *"run view"*) echo "the failed step's log" ;;
    esac
    exit 0
  SH

  def setup
    @dir = Dir.mktmpdir("pin-watch")
    @origin = File.join(@dir, "origin.git")
    @work = File.join(@dir, "work")
    git(@dir, "init", "--quiet", "--bare", "--initial-branch=trunk", @origin)
    git(@dir, "clone", "--quiet", @origin, @work)
    git(@work, "checkout", "--quiet", "-b", "trunk")
    FileUtils.mkdir_p(File.join(@work, "runtime"))
    File.write(File.join(@work, "runtime", "upstreams.yml"), "watched: {}\n")
    File.write(File.join(@work, ".gitignore"), "/tmp/\n")
    FileUtils.mkdir_p(File.join(@work, "tasks"))
    TASKS.each { |name, ruby| File.write(File.join(@work, "tasks", name), ruby.gsub("DIR", @dir)) }
    FileUtils.mkdir_p(File.join(@work, "bin"))
    File.write(File.join(@work, "bin", "check"), CHECK.gsub("DIR", @dir))
    git(@work, "add", "--all")
    git(@work, "commit", "--quiet", "-m", "base")
    git(@work, "push", "--quiet", "origin", "trunk")
    FileUtils.mkdir_p(File.join(@dir, "bin"))
    File.write(File.join(@dir, "bin", "gh"), FAKE_GH.gsub("DIR", @dir), perm: 0o755)
    File.write(File.join(@dir, "bin", "bundle"), FAKE_BUNDLE.gsub("DIR", @dir), perm: 0o755)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_each_pin_behind_moves_in_a_commit_of_its_own_and_lands_on_trunk
    report("libffi" => "newer", "zlib" => "newer", "openssl" => "current")

    out, status = watch

    assert_predicate status, :success?, out
    assert_equal ["chore: move zlib to 2", "chore: move libffi to 2", "base"], subjects
    assert_equal "libffi\nzlib\n", git(handed, "show", "FETCH_HEAD:runtime/pins.txt")
    assert_equal ["runtime/pins.txt"], git(handed, "diff", "--name-only", "FETCH_HEAD~2", "FETCH_HEAD").lines(chomp: true)
  end

  # The push job, which holds the release App's token, pushes the moves;
  # the watch, which runs the tasks and the gate, never holds it. It names
  # the commit it made the moves on, which the push job finds on trunk.
  def test_the_moves_are_handed_on_with_the_commit_they_were_made_on_and_nothing_is_pushed
    report("libffi" => "newer")

    out, status = watch

    assert_predicate status, :success?, out
    assert_equal ["base"], trunk
    assert_equal git(@dir, "--git-dir", @origin, "rev-parse", "trunk"), File.read(File.join(@work, "tmp", "pin-moves", "base"))
    assert_includes out, "Handed on for the push to trunk:"
  end

  # The gate passed each move on the commit it was made on, so a trunk
  # that moved under the watch starts it over on trunk's new tip.
  def test_when_trunk_moves_under_the_watch_it_moves_the_pins_again_on_the_new_tip
    report("libffi" => "newer")
    other = File.join(@dir, "other")
    git(@dir, "clone", "--quiet", @origin, other)
    File.write(File.join(other, "README.md"), "more\n")
    git(other, "add", "--all")
    git(other, "commit", "--quiet", "-m", "docs: say more")
    git(other, "push", "--quiet", "origin", "HEAD:refs/heads/other")
    FileUtils.touch(File.join(@dir, "race"))

    out, status = watch

    assert_predicate status, :success?, out
    assert_equal ["chore: move libffi to 2", "docs: say more", "base"], subjects
    assert_equal git(other, "rev-parse", "HEAD"), File.read(File.join(@work, "tmp", "pin-moves", "base"))
  end

  def test_a_pin_that_fails_its_move_or_its_checks_is_left_and_the_rest_land_and_the_job_fails
    report("libffi" => "newer", "zlib" => "newer", "openssl" => "newer")
    FileUtils.touch(File.join(@dir, "fail.move.zlib"))
    FileUtils.touch(File.join(@dir, "fail.check.openssl"))

    out, status = watch

    assert_equal 1, status.exitstatus, out
    assert_equal ["chore: move libffi to 2", "base"], subjects
    assert_includes out, "not the file its SHA-256 names"
    assert_includes out, "zlib: no such release"
  end

  # Each move passes the gate a person's push passes before the push,
  # bin/check of its commit and then bundle exec rake, without the
  # tokens; one that fails it, or whose rake changes a file, is left, and
  # the rest land.
  def test_a_move_that_fails_the_gate_a_persons_push_passes_is_left_and_the_rest_land
    report("libffi" => "newer", "zlib" => "newer")
    FileUtils.touch(File.join(@dir, "fail.gate.zlib"))

    out, status = watch("GH_TOKEN" => "secret", "GITHUB_TOKEN" => "secret")

    assert_equal 1, status.exitstatus, out
    assert_equal ["chore: move libffi to 2", "base"], subjects
    assert_includes out, "bin/check failed on zlib"
    assert_equal ["HEAD~1 no token"], File.readlines(File.join(@dir, "check.log"), chomp: true).uniq
    assert_includes File.read(File.join(@dir, "bundle.log")), "exec rake\n"
  end

  def test_a_move_whose_rake_changes_a_file_is_left
    report("libffi" => "newer")
    FileUtils.touch(File.join(@dir, "rake.changes"))

    out, status = watch

    assert_equal 1, status.exitstatus, out
    assert_equal ["base"], subjects
    assert_empty git(@work, "status", "--porcelain")
  end

  # A move without its hold could take a pin back to the release a
  # revert took it from, so a hold that fails the gate moves nothing.
  def test_a_hold_that_fails_the_gate_is_left_and_nothing_moves
    report("libffi" => "newer")
    File.write(File.join(@dir, "holds.tsv"), "zlib\t1.3.3\tabc123\n")
    FileUtils.touch(File.join(@dir, "fail.gate.nothing"))

    out, status = watch

    assert_equal 1, status.exitstatus, out
    assert_equal ["base"], subjects
  end

  def test_an_unread_upstream_fails_the_job_and_the_rest_still_land
    report("libffi" => "newer")
    File.write(File.join(@dir, "watch.status"), "1")

    out, status = watch

    assert_equal 1, status.exitstatus, out
    assert_equal ["chore: move libffi to 2", "base"], subjects
  end

  def test_nothing_behind_pushes_nothing
    report("libffi" => "current")

    out, status = watch

    assert_predicate status, :success?, out
    assert_equal ["base"], subjects
  end

  def test_asked_not_to_push_it_moves_and_checks_and_pushes_nothing
    report("libffi" => "newer")

    out, status = watch("PIN_WATCH_PUSH" => "false")

    assert_predicate status, :success?, out
    assert_equal ["base"], subjects
    assert_includes out, "Pushed nothing, as asked"
    refute_path_exists File.join(@work, "tmp", "pin-moves")
    refute_includes File.read(File.join(@dir, "gh.log")), "issue", "a run that pushes nothing opens or closes no issue" if File.exist?(File.join(@dir, "gh.log"))
  end

  # A revert of a move holds the pin back in a commit of its own, and the
  # hold gets one issue with the red run's log; the issue of a hold that
  # is gone is closed, and one that exists already is not opened again.
  def test_a_hold_is_committed_and_gets_one_issue_and_the_issue_of_a_hold_that_is_gone_is_closed
    report({})
    File.write(File.join(@dir, "holds.tsv"), "libffi\t3.7.1\thttps://github.com/setdef/Fledge/actions/runs/42\nzlib\t1.3.3\tabc123\n")
    File.write(File.join(@dir, "issues.json"), JSON.generate([
      { "number" => 7, "title" => "Pin held back: zlib 1.3.3", "state" => "CLOSED" },
      { "number" => 8, "title" => "Pin held back: openssl 3.5.11", "state" => "OPEN" },
    ]))

    out, status = watch

    assert_predicate status, :success?, out
    assert_equal ["chore: hold back the pins whose moves were reverted", "base"], subjects
    refute_includes git(handed, "log", "-1", "--format=%B", "FETCH_HEAD"), "Provenance"
    gh = File.read(File.join(@dir, "gh.log"))

    assert_equal 1, gh.scan("issue create").size, gh
    assert_includes gh, "--title Pin held back: libffi 3.7.1"
    assert_includes gh, "run view 42"
    assert_match(/^issue close 8 /, gh)
  end

  private def report(statuses)
    File.write(File.join(@dir, "report.json"), JSON.generate(statuses.map { |name, status| { "name" => name, "status" => status } }))
  end

  private def watch(env = {})
    env = GIT_ENV.merge("PATH" => "#{File.join(@dir, 'bin')}:#{ENV.fetch('PATH')}", "GITHUB_REPOSITORY" => "setdef/Fledge",
      "GITHUB_SERVER_URL" => "https://github.com").merge(env)
    Open3.capture2e(env, "bash", SCRIPT, chdir: @work)
  end

  # The subjects of the moves the watch handed on, down to trunk's, or
  # trunk's alone when it handed none on.
  private def subjects
    clone = handed or return trunk
    git(clone, "log", "--format=%s", "FETCH_HEAD").lines(chomp: true)
  end

  private def trunk
    git(@dir, "--git-dir", @origin, "log", "--format=%s", "trunk").lines(chomp: true)
  end

  # A clone of origin with the moves the watch handed on fetched from
  # their bundle, as the push job takes them; nil when it handed none on.
  private def handed
    bundle = File.join(@work, "tmp", "pin-moves", "moves.bundle")
    return unless File.exist?(bundle)

    clone = File.join(@dir, "push")
    git(@dir, "clone", "--quiet", @origin, clone) unless Dir.exist?(clone)
    git(clone, "fetch", "--quiet", bundle, "HEAD")
    clone
  end

  private def git(dir, *args)
    out, status = Open3.capture2e(GIT_ENV, "git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out
  end
end
