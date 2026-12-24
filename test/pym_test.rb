# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/process_checks"
require_relative "../tasks/pym"

# How Fledge runs pym (tasks/pym.rb), and what it reads of pym's
# clear-text log, in the form pym's documentation gives
# (docs/reference/reporters-and-logs.md at v0.1.6).
class PymTest < Minitest::Test
  include ProcessChecks

  LOG = <<~TEXT

    All poka-yokes/invoice_test.rb
      ✓ test_discount_above_the_threshold (rejected 13)

    [NoControls] BlockStatement
    lib/invoice.rb:33:5
    -       today > @due_on
    +       nil

    [FalselyAccepted] EqualityOperator
    lib/invoice.rb:25:5
    -       subtotal >= DISCOUNT_THRESHOLD ? subtotal * DISCOUNT_RATE : 0
    +       subtotal > DISCOUNT_THRESHOLD ? subtotal * DISCOUNT_RATE : 0
    Controls:
        test_discount_above_the_threshold


    [NoControls] ArrayDeclaration
    lib/fledge/list.rb:4:12
    -     NAMES = [
    -       "a",
    -     ].freeze
    +     NAMES = [].freeze

    Ran 0.95 poka-yokes per red rabbit on average.
    ------------|--------------------|
    Miss rate 27.27%, in the yellow zone.
  TEXT

  def misses = Pym::Log.new(LOG).misses

  def test_the_log_lists_each_miss_with_its_place_status_and_construct
    assert_equal [
      ["lib/invoice.rb", 33, 5, "NoControls", "BlockStatement"],
      ["lib/invoice.rb", 25, 5, "FalselyAccepted", "EqualityOperator"],
      ["lib/fledge/list.rb", 4, 12, "NoControls", "ArrayDeclaration"],
],
      misses.map { |miss| [miss.path, miss.line, miss.column, miss.status, miss.construct] }
  end

  # The lines of controls after a miss that the tests passed are no part
  # of its code or its change.
  def test_a_miss_holds_the_lines_of_its_code_and_of_its_change
    falsely = misses[1]

    assert_equal ["    subtotal >= DISCOUNT_THRESHOLD ? subtotal * DISCOUNT_RATE : 0"], falsely.code
    assert_equal ["    subtotal > DISCOUNT_THRESHOLD ? subtotal * DISCOUNT_RATE : 0"], falsely.change
    assert_equal 3, misses[2].code.size
  end

  # A miss's fingerprint leaves out its line, so that an edit above it
  # leaves it as it was.
  def test_a_fingerprint_is_the_status_construct_and_first_lines_without_the_place
    assert_equal ["NoControls", "ArrayDeclaration", "NAMES = [", "NAMES = [].freeze"], misses[2].fingerprint
    assert_equal misses[2].fingerprint, misses[2].with(line: 40, column: 1).fingerprint
  end

  # pym says a static change ran through every poka-yoke, where it names
  # the controls of any other.
  def test_a_miss_in_code_that_runs_as_its_file_loads_is_static
    log = Pym::Log.new("[FalselyAccepted] Regex\nlib/a.rb:1:1\n-   X = /\\Aa/\n+   X = /a/\nRan this red rabbit through every poka-yoke.\n\n")

    assert_predicate log.misses.first, :static
    assert_equal %w[FalselyAccepted Regex X\ =\ /\\Aa/ X\ =\ /a/], log.misses.first.fingerprint
    assert_equal [false, false, false], misses.map(&:static)
  end

  def test_a_miss_reads_as_its_place_and_what_changed
    assert_equal "lib/invoice.rb:33:5: [NoControls] BlockStatement: today > @due_on => nil", misses[0].to_s
  end

  # A change to nothing, such as a block emptied, shows no line after "+".
  def test_a_change_to_nothing_has_an_empty_first_line
    log = Pym::Log.new("[NoControls] BlockStatement\nlib/a.rb:1:1\n-   x\n\n")

    assert_equal ["NoControls", "BlockStatement", "x", ""], log.misses.first.fingerprint
  end

  def test_a_log_of_no_misses_lists_none
    assert_empty Pym::Log.new("Miss rate n/a: 0 red rabbits detected or missed.\n").misses
  end

  SOURCE = "module Invoice\n  RATE = { \"🙂\" => 1, \"b\" => 2 }.freeze\n\n  def due?(today) = today >= @due_on\n\n  NAMES = [\n    \"a\",\n  ].freeze\nend\n"

  def change(status, construct, replacement, from, to) = { "mutatorName" => construct, "replacement" => replacement, "status" => status, "location" => { "start" => { "line" => from[0], "column" => from[1] }, "end" => { "line" => to[0], "column" => to[1] } } }

  def report(*changes) = Pym::Report.new("files" => { "lib/invoice.rb" => { "source" => SOURCE, "mutants" => changes } })

  # pym's JSON log gives each change's place and replacement, from which
  # the clear-text log shows the code and the code with the change. pym
  # counts a column in UTF-16's units, two of them for "🙂".
  def test_a_report_shows_each_change_with_a_status_as_the_clear_text_log_would
    shown = report(
      change("Ignored", "StringLiteral", "\"\"", [2, 23], [2, 26]),
      change("Survived", "EqualityOperator", ">", [4, 27], [4, 29]),
      change("Ignored", "ArrayDeclaration", "[]", [6, 11], [8, 4]),
    ).changes("lib/invoice.rb", "Ignored")

    assert_equal [
      ["StringLiteral", "RATE = { \"🙂\" => 1, \"b\" => 2 }.freeze", "RATE = { \"🙂\" => 1, \"\" => 2 }.freeze"],
      ["ArrayDeclaration", "NAMES = [", "NAMES = [].freeze"],
], shown
  end

  # A change's fingerprint without its status is what the report shows.
  def test_a_report_shows_a_change_as_its_miss_fingerprint_without_the_status
    miss = Pym::Log.new("[FalselyAccepted] EqualityOperator\nlib/invoice.rb:4:27\n-     def due?(today) = today >= @due_on\n+     def due?(today) = today > @due_on\n\n").misses.first

    assert_equal [miss.fingerprint.drop(1)], report(change("Survived", "EqualityOperator", ">", [4, 27], [4, 29])).changes("lib/invoice.rb", "Survived")
  end

  def test_a_report_shows_the_changes_with_any_of_several_statuses
    shown = report(change("Timeout", "EqualityOperator", ">", [4, 27], [4, 29]), change("RuntimeError", "EqualityOperator", "<=", [4, 27], [4, 29]), change("Killed", "EqualityOperator", "<", [4, 27], [4, 29]))

    assert_equal %w[> <=].map { |sign| "def due?(today) = today #{sign} @due_on" }, shown.changes("lib/invoice.rb", "Timeout", "RuntimeError").map(&:last)
  end

  def test_a_report_shows_nothing_of_a_file_it_lacks
    assert_empty report.changes("lib/other.rb", "Ignored")
    assert_empty Pym::Report.new({}).changes("lib/invoice.rb", "Ignored")
  end

  # Only the unit tests run: the integration tier builds apps, and a
  # fixture's tests are its app's.
  def test_a_verification_runs_the_unit_tests_over_its_files
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb lib/b.rb], log: "/r/log").arguments

    assert_equal %w[verify --no-color --reporters clear-text,json], arguments.first(4)
    assert_equal %w[--scope lib/a.rb lib/b.rb], arguments.last(3)
    assert_equal Pym::TEST_FILES, arguments.each_cons(2).select { |flag, _| flag == "--minitest.test-files" }.map(&:last)
    refute_includes arguments, "--green-rabbit-test-only"
  end

  def test_a_verification_given_test_files_runs_those_alone
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log", tests: %w[test/a_test.rb]).arguments

    assert_equal %w[test/a_test.rb], arguments.each_cons(2).select { |flag, _| flag == "--minitest.test-files" }.map(&:last)
  end

  # A change in code that runs as its file loads takes a process that
  # loads every test, so a verification can leave those changes out.
  def test_a_verification_can_leave_out_static_changes
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log", ignore_static: true).arguments

    assert_includes arguments, "--ignore-static"
    assert_operator arguments.index("--ignore-static"), :<, arguments.index("--scope")
    refute_includes Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log").arguments, "--ignore-static"
  end

  # Verifications that run at the same time share the computer's
  # processors, so each says how many processes pym may run.
  def test_a_verification_can_say_how_many_processes_pym_runs
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log", processes: 3).arguments

    assert_equal %w[--concurrency 3], arguments.each_cons(2).find { |words| words.first == "--concurrency" }
    assert_operator arguments.index("--concurrency"), :<, arguments.index("--scope")
    refute_includes Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log").arguments, "--concurrency"
  end

  # A verification can give each change more time before pym ends it
  # with Timeout.
  def test_a_verification_can_give_changes_longer_time_limits
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log", longer_limits: true).arguments

    assert_equal %w[--timeout-factor 5 --timeout-ms 30000], arguments[arguments.index("--timeout-factor"), 4]
    assert_operator arguments.index("--timeout-factor"), :<, arguments.index("--scope")
    refute_includes Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log").arguments, "--timeout-factor"
  end

  # pym's reference, "concurrency", at v0.2.7: every processor of a
  # computer with 4 or fewer, and all but one of a computer with more.
  def test_one_verification_runs_the_processes_pym_runs_by_default
    assert_equal [1, 4, 4, 23], [1, 4, 5, 24].map { |processors| Pym.processes(processors:) }
  end

  # pym writes no JSON log of a verification that ends after the green
  # rabbit test, and lists the changes no test runs in the clear-text one.
  def test_a_green_verification_stops_after_the_green_rabbit_test_with_the_clear_text_log_alone
    arguments = Pym::Verification.new(tool: nil, root: "/r", files: %w[lib/a.rb], log: "/r/log", green: true).arguments

    assert_includes arguments, "--green-rabbit-test-only"
    assert_equal "clear-text", arguments[arguments.index("--reporters") + 1]
  end

  # A pym that prints +log+ and exits with +status+, with the variables the
  # tool gives it.
  StandIn = Struct.new(:log, :status) do
    def command(*) = [RbConfig.ruby, "-e", "print ENV.fetch('MARK'), #{log.inspect}; exit #{status}"]
    def environment = { "MARK" => "" }
  end

  # pym exits with 1 when the miss rate is over its andon rate, which a
  # finished verification may be; Fledge sets none, and reads the log.
  def test_a_verification_that_pym_finishes_answers_its_log
    Dir.mktmpdir do |dir|
      [0, 1].each do |status|
        log = Pym::Verification.new(tool: StandIn.new(LOG, status), root: dir, files: %w[lib/a.rb], log: File.join(dir, "logs", "full.txt")).run

        assert_equal 3, log.misses.size
      end
    end
  end

  # A pym still running at its deadline is stopped, with everything it
  # started, and the check goes on without its result.
  def test_a_verification_past_its_deadline_is_stopped
    Dir.mktmpdir do |dir|
      sleeper = Struct.new(:x) do
        def command(*) = [RbConfig.ruby, "-e", "sleep 60"]
        def environment = {}
      end
      times = [0, 10].each
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      error = assert_raises(Pym::Late) do
        Pym::Verification.new(tool: sleeper.new, root: dir, files: %w[lib/a.rb], log: File.join(dir, "full.txt")).run(deadline: 5, clock: -> { times.next })
      end
      assert_includes error.message, "lib/a.rb"
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 30
    end
  end

  # pym starts outside Bundler's environment, as it would from a shell.
  # rake misses starts a verification while another runs in a thread
  # beside it, so giving pym that environment must leave this process's
  # alone, which both threads share.
  def test_a_verification_starts_pym_outside_bundler_and_leaves_this_processs_environment_alone
    Dir.mktmpdir do |dir|
      started = File.join(dir, "started")
      watcher = Struct.new(:started) do
        def command(*) = [RbConfig.ruby, "-e", "File.write(#{started.inspect}, ''); sleep 0.05 until File.exist?('go'); print ENV.fetch('PYM_TEST_MARK', 'unset'), ' ', ENV.fetch('MARK', 'unset')"]
        def environment = { "MARK" => "given" }
      end
      ENV["PYM_TEST_MARK"] = "this process"
      running = Thread.new { Pym::Verification.new(tool: watcher.new(started), root: dir, files: %w[lib/a.rb], log: File.join(dir, "full.txt")).run }
      sleep 0.05 until File.exist?(started)
      seen = ENV.fetch("PYM_TEST_MARK", nil)
      File.write(File.join(dir, "go"), "")
      running.join

      assert_equal "this process", seen
      assert_equal "unset given", File.read(File.join(dir, "full.txt"))
    ensure
      ENV.delete("PYM_TEST_MARK")
    end
  end

  # pym is in a process group of its own, which Ctrl-C at a terminal
  # never reaches, so the run that waits on it ends it when interrupted.
  def test_an_interrupted_verification_ends_pym
    Dir.mktmpdir do |dir|
      marker = File.join(dir, "pid")
      sleeper = Struct.new(:marker) do
        def command(*) = [RbConfig.ruby, "-e", "File.write(#{marker.inspect}, Process.pid.to_s); sleep 60"]
        def environment = {}
      end
      waiting = Thread.new { Pym::Verification.new(tool: sleeper.new(marker), root: dir, files: %w[lib/a.rb], log: File.join(dir, "full.txt")).run }
      sleep 0.05 until File.size?(marker)

      waiting.raise(Interrupt)
      assert_raises(Interrupt) { waiting.join }

      assert gone?(Integer(File.read(marker))), "pym still runs"
    end
  end

  def test_a_verification_pym_cant_finish_fails
    Dir.mktmpdir do |dir|
      error = assert_raises(Pym::Error) do
        Pym::Verification.new(tool: StandIn.new("", 2), root: dir, files: %w[lib/a.rb], log: File.join(dir, "full.txt")).run
      end
      assert_includes error.message, "exit status 2"
    end
  end

  def test_the_tool_starts_pyms_executable_from_the_unpacked_gem_on_this_ruby
    Dir.mktmpdir do |dir|
      gem = build_gem(dir)
      command = Pym::Tool.new(root: dir, gem:).command("--version")
      folder = command[2].delete_suffix("/lib")

      assert_equal [RbConfig.ruby, "-I"], command.first(2)
      assert_equal [File.join(folder, "exe", "pym"), "--version"], command.last(2)
      assert_path_exists File.join(folder, "exe", "pym")
      assert_equal File.join(dir, "tmp", "pym"), File.dirname(folder)
    end
  end

  # A second run takes the gem it unpacked before, by the gem's digest.
  def test_the_tool_unpacks_a_gem_once
    Dir.mktmpdir do |dir|
      tool = Pym::Tool.new(root: dir, gem: build_gem(dir))
      folder = tool.command.fetch(2)
      File.write(File.join(folder, "marker"), "")

      assert_equal folder, tool.command.fetch(2)
      assert_path_exists File.join(folder, "marker")
    end
  end

  # rake misses starts a verification while the green rabbit test's runs
  # beside it, and both ask the one tool for its command on a fresh checkout.
  def test_the_tool_unpacks_a_gem_once_for_threads_that_ask_together
    Dir.mktmpdir do |dir|
      tool = Pym::Tool.new(root: dir, gem: build_gem(dir))
      start = Queue.new
      threads = Array.new(16) { Thread.new { start.pop.then { tool.command.fetch(2) } } }
      16.times { start << true }

      assert_equal 1, threads.map(&:value).uniq.size
    end
  end

  def test_the_tool_says_why_it_has_no_gem_to_run
    error = assert_raises(Pym::Error) { Pym::Tool.new(root: "/r", gem: "").command }
    assert_includes error.message, "FLEDGE_PYM is empty"

    error = assert_raises(Pym::Error) { Pym::Tool.new(root: "/r", gem: "/nowhere/pym").command }
    assert_includes error.message, "/nowhere/pym"
  end

  def test_the_tests_see_the_path_pym_started_with
    assert_equal ENV.fetch("PATH", ""), Pym::Tool.new(root: "/r").environment.fetch("FLEDGE_TESTS_PATH")
  end

  # pym runs the tests many times over, and a test that writes to the
  # step's summary would bury the lines the check writes there.
  def test_the_tests_under_pym_see_no_step_summary
    environment = Pym::Tool.new(root: "/r").environment

    assert environment.key?("GITHUB_STEP_SUMMARY")
    assert_nil environment.fetch("GITHUB_STEP_SUMMARY")
  end

  # A gem whose files are exe/pym and lib/pym.rb, as pym's gem lays out
  # its executable and code.
  private def build_gem(dir)
    source = File.join(dir, "source")
    FileUtils.mkdir_p([File.join(source, "exe"), File.join(source, "lib")])
    File.write(File.join(source, "exe", "pym"), "puts 'pym'\n")
    File.write(File.join(source, "lib", "pym.rb"), "")
    spec = Gem::Specification.new do |s|
      s.name = "pym"
      s.version = "0.1.6"
      s.summary = "pym"
      s.authors = ["setdef"]
      s.files = %w[exe/pym lib/pym.rb]
    end
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(source) { Gem::Package.build(spec, true) } }
    File.join(source, "pym-0.1.6.gem")
  end
end
