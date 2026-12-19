# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "yaml"
require_relative "pym"

# The record of what lib/'s tests miss, test/misses.yml, and the check
# that holds each file of lib/ to it (issue 192): no push leaves a file
# with more misses than the record gives it, a file that improves takes
# its record along in the same push, and a file the record lacks has none.
# A miss is a change pym makes that no test runs, or that every test
# running it passes (tasks/pym.rb). CONTRIBUTING.md's goal, 100%, is a
# record whose every file lists none.
module Misses
  # The record's path, relative to the repository.
  PATH = "test/misses.yml"

  # The paths of lib/'s Ruby files, the files the record holds.
  LIB = %r{\Alib/.*\.rb\z}

  # What the record holds for one file of lib/: each miss's fingerprint
  # (Pym::Miss#fingerprint), sorted; the test files whose tests run
  # the file's code, which tells which files a change to a test can reach;
  # the fingerprints of the misses in static code, which are some of the
  # misses; and the changes whose tests end unsure even with longer time
  # limits (Check::UNSURE), each as Pym::Report#changes shows it, such as
  # a change that never ends.
  Entry = Data.define(:misses, :tests, :static, :unsure) do
    def initialize(misses:, tests:, static: [], unsure: []) = super
    # The entry of a file the record lacks: a file that is new is tested
    # whole.
    def self.none = new(misses: [], tests: [])

    # This entry's misses that +other+ lacks, counting each fingerprint
    # as often as it occurs, as when a line repeats in a file.
    def beyond(other) = Misses.without(misses, other.misses)

    # The misses of the changes no test runs.
    def uncontrolled = misses.select { |miss| miss.first == "NoControls" }

    # This entry, measured by a run that left out +changes+ (each as
    # Pym::Report#changes shows it), with each miss of +base+ among them
    # added: the run says nothing of those, so they stay as the record at
    # the base has them, for the check after the push to hold. pym leaves
    # out every static change under --ignore-static, so they are static
    # misses, and the entry lists them so. A static change whose code a
    # test also runs isn't left out: the run measures it as any other. The
    # changes of +base+ that ended unsure and that the run left out stay
    # unsure, for the same reason.
    def with_left_out(base, changes)
      kept = base.among(changes)
      with(misses: (misses + kept).sort, static: (static + kept).sort, unsure: (unsure + Misses.within(base.unsure, changes)).sort)
    end

    # The changes that this entry's run ended unsure and that +base+, the
    # entry at the base, doesn't list as unsure: those a busy computer can
    # have slowed past their time limits.
    def doubted(base) = Misses.without(unsure, base.unsure)

    # This entry, with each of +doubted+ (changes that its run ended
    # unsure) as +again+, the entry of a run with longer time limits, has
    # it: a miss there is a miss, and one unsure there is unsure.
    def with_settled(doubted, again)
      with(misses: (misses + again.among(doubted)).sort, unsure: (Misses.without(unsure, doubted) + Misses.within(again.unsure, doubted)).sort)
    end

    # This entry's misses whose changes are among +changes+ (each as
    # Pym::Report#changes shows it), each as often as both have it.
    def among(changes)
      room = changes.tally
      misses.select { |miss| (room[miss.drop(1)] = room.fetch(miss.drop(1), 0) - 1) >= 0 }
    end
  end

  # The +items+ that +others+ lacks, counting each as often as it occurs.
  def self.without(items, others)
    left = others.tally
    items.reject { |item| (left[item] = left.fetch(item, 0) - 1) >= 0 }
  end

  # The +items+ that +others+ has too, each as often as both have it.
  def self.within(items, others)
    room = others.tally
    items.select { |item| (room[item] = room.fetch(item, 0) - 1) >= 0 }
  end

  # test/misses.yml: an Entry for each file of lib/, by its path.
  class Record
    HEADER = <<~TEXT
      # What lib/'s unit tests miss, by file, as pym finds it: each change pym
      # makes that no test runs (NoControls), or that every test running it
      # passes (FalselyAccepted), as [status, construct, code, change], and the
      # test files whose tests run the file's code. A file may never list
      # more misses than this, and lists fewer in the push that removes one
      # (tasks/misses.rb). rake misses writes it; 100% is a file with no
      # misses. Edit the tests, not this file.
    TEXT

    # The record in +text+, the file's contents, or an empty record for nil.
    def self.parse(text)
      data = text ? YAML.safe_load(text) || {} : {}
      new(data.to_h { |path, entry| [path, Entry.new(misses: entry.fetch("misses", []), tests: entry.fetch("tests", []), static: entry.fetch("static", []), unsure: entry.fetch("unsure", []))] })
    end

    attr_reader :entries

    def initialize(entries)
      @entries = entries
    end

    # The entry of the file at +path+, or Entry.none.
    def [](path) = @entries.fetch(path, Entry.none)

    # The paths whose entries differ from +other+'s.
    def changed_since(other) = (@entries.keys | other.entries.keys).reject { |path| self[path] == other[path] && @entries.key?(path) == other.entries.key?(path) }

    # The paths whose entries list one of +tests+.
    def reached_by(tests) = @entries.select { |_, entry| !(entry.tests & tests).empty? }.keys

    # This record with +measured+ (entries by path) in place of the entries it had, and
    # without the entries of +gone+, the paths that are no longer in lib/.
    def with(measured, gone: [])
      self.class.new(@entries.merge(measured).except(*gone).sort.to_h)
    end

    # The record as the file holds it, one line for each miss, in JSON's
    # syntax, which YAML reads, so that a change to one miss is a change
    # to one line.
    def dump
      HEADER + @entries.sort.map do |path, entry|
        ["#{path}:", *list("misses", entry.misses.sort), *list("tests", entry.tests.sort), *optional("static", entry.static), *optional("unsure", entry.unsure)].join("\n") << "\n"
      end.join
    end

    private def optional(name, items) = items.empty? ? [] : list(name, items.sort)

    private def list(name, items)
      items.empty? ? ["  #{name}: []"] : ["  #{name}:", *items.map { |item| "  - #{JSON.generate(item)}" }]
    end
  end

  # What one run of pym measured: the Entry of each file it verified, by
  # path (+entries+); the misses its clear-text log lists, by path, for the
  # lines of a failure's message (+misses+); and its JSON log (+report+, a
  # Pym::Report).
  Run = Data.define(:entries, :misses, :report)

  # The Entry of each file a verification measured: its misses from pym's
  # clear-text +log+ (a Pym::Log), and, from pym's JSON log (+json+, its
  # parsed contents, or nil for a verification that stopped after the
  # green rabbit test), the test files whose tests run the code of the
  # file's changes. A change made in code that runs as its file loads
  # runs through every test (a static change, in pym's words), so it is
  # left out: it would make every file reached by every test.
  class Measurement
    def initialize(log:, files:, json: nil)
      @log = log
      @files = files
      @json = json
    end

    # The Entry of each of the files measured, by path.
    def entries
      misses = @log.misses.group_by(&:path)
      @files.to_h do |path|
        found = misses.fetch(path, [])
        [path, Entry.new(misses: found.map(&:fingerprint).sort, tests: tests_of(path), static: found.select(&:static).map(&:fingerprint).sort)]
      end
    end

    private def tests_of(path)
      return [] unless @json

      @json.dig("files", path, "mutants").to_a.reject { |mutant| mutant["static"] }.flat_map { |mutant| mutant.fetch("coveredBy", []) }
        .filter_map { |test| test_files[test] }.uniq.sort
    end

    private def test_files
      @test_files ||= @json.fetch("testFiles", {}).each_with_object({}) do |(file, entry), found|
        entry.fetch("tests", []).each { |test| found[test.fetch("id")] = file }
      end
    end
  end

  # Which files of lib/ a change can have made worse, among +present+
  # (the files of lib/ now): those it changes, those whose entry it
  # changes in the record, those reached by a test file it changes, and
  # those where the changes no test runs (+uncontrolled+, the
  # fingerprints of each file's, from a green rabbit test over all of
  # lib/) differ from the record's. +base+ is the record at the commit the
  # change is compared with, +head+ the record it leaves.
  class Selection
    def initialize(changed:, base:, head:, present:, uncontrolled: nil)
      @changed = changed
      @base = base
      @head = head
      @present = present
      @uncontrolled = uncontrolled
    end

    # The files to verify in full, sorted.
    def files = prioritized.sort

    # The same files, the surest to have changed first, for a check that
    # has time for only some: those the change touches, those whose entry
    # it changes, those whose unrun code differs from the record, then
    # those that only a changed test file reaches; each tier sorted.
    def prioritized = (touched + [escaped, reached_by_tests].flat_map(&:sort)).uniq & @present

    # The first of those, which the green rabbit test has no part in: the
    # files the change touches, then those whose entry it changes.
    def touched = [@changed.grep(LIB), @head.changed_since(@base)].flat_map(&:sort).uniq & @present

    # Every file the green rabbit test has no part in: those the change
    # touches, then those a test file it changes reaches.
    def reached = (touched + reached_by_tests.sort).uniq & @present

    # The files of lib/ the record lists that are no longer there.
    def gone = (@base.entries.keys | @head.entries.keys) - @present

    private def reached_by_tests = @base.reached_by(@changed.select { |path| path.start_with?("test/") && path.end_with?("_test.rb") })

    private def escaped
      return [] unless @uncontrolled

      @present.reject { |path| @uncontrolled.fetch(path, []).sort == @base[path].uncontrolled.sort }
    end
  end

  # The unit test files that a verification of a file of lib/ runs, under
  # +root+: those that can reject its changes, which take far less time
  # than every unit test. Only a test that runs a change's code can reject
  # it, and the entry of the file in +base+, the record at the base, lists
  # the test files whose tests do; to them come those of each file of lib/
  # the change touches (+changed+), whose code can now lead a test into
  # this file's, and the unit test files the change touches. A static
  # change runs as its file loads, so any test can reject it; the check
  # verifies again with every unit test a file these show worse
  # (Check#judge_each). A change to anything else that a test reads, such
  # as a test helper or a fixture, can change what any test runs, and then
  # each verification runs every unit test (Pym::TEST_FILES), as it does
  # for a file that none of these test files is left for.
  class Controls
    # The paths whose change leaves what the other tests run to the
    # entries and to the changed test files: lib/'s Ruby, the test files,
    # and the record.
    FOLLOWED = Regexp.union(LIB, %r{\Atest/.*_test\.rb\z}, /\A#{Regexp.escape(PATH)}\z/)

    def initialize(changed:, base:, root:)
      @changed = changed
      @base = base
      @root = root
    end

    # The test files for the file at +path+, sorted, or Pym::TEST_FILES.
    def of(path)
      return Pym::TEST_FILES unless followed?

      found = [path, *@changed.grep(LIB)].flat_map { |each| @base[each].tests } | unit_tests
      found = found.select { |test| File.file?(File.join(@root, test)) }.sort
      found.empty? ? Pym::TEST_FILES : found
    end

    private def followed? = @changed.grep(MEASURED).all? { |path| path.match?(FOLLOWED) }

    private def unit_tests = @changed.grep(%r{\Atest/.*_test\.rb\z}).grep_v(%r{\Atest/(?:integration|fixtures)/})
  end

  # The verdict on +measured+ (entries by path, of the files verified in
  # full) against +base+, the record at the commit compared with, and
  # +head+, the record the change leaves, for which +gone+ lists the files
  # no longer in lib/. Each failure is a sentence that gives the file, and
  # for a miss the base lacks, its line.
  class Judgment
    def initialize(measured:, base:, head:, misses: {}, gone: [])
      @measured = measured
      @base = base
      @head = head
      @misses = misses
      @gone = gone
    end

    # Every failure, in the order of the files: each that got worse, each
    # whose record lags behind it, and each the record lists that is gone.
    # A difference in a file's test files alone is no lag: the list only
    # chooses the tests that verify the file (Controls), and a file that
    # shows more misses under them is verified again with every unit test.
    def failures = regressions + lags + stale

    # The failures of the files that got worse, each naming the file, and
    # the line of each miss the base lacks.
    def regressions
      @measured.sort.select { |path, entry| worse?(path, entry) }.flat_map { |path, entry| regression(path, entry) }
    end

    # What was measured of each file that got no worse, by path.
    def kept = @measured.reject { |path, entry| worse?(path, entry) }

    private def worse?(path, entry) = entry.misses.size > @base[path].misses.size

    private def regression(path, entry)
      found = entry.beyond(@base[path])
      allowed = @base[path].misses.size
      lines = @misses.fetch(path, []).select { |miss| found.include?(miss.fingerprint) }.map { |miss| "  #{miss}" }
      whole = allowed.zero? ? ", since a file it lacks is tested whole" : ""
      ["#{path} has #{entry.misses.size} misses, where #{PATH} allows #{allowed}#{whole}. Those it lacks:", *lines]
    end

    private def lags
      kept.sort.reject { |path, entry| @head[path].misses.sort == entry.misses.sort }.flat_map do |path, entry|
        ["#{path}: its entry in #{PATH} isn't what pym measured; run rake misses, and commit #{PATH}", *differences(@head[path], entry), *static_hint(@head[path], entry)]
      end
    end

    # rake misses leaves out every static change, so it can't bring up a
    # record whose static misses differ from what pym measured.
    private def static_hint(recorded, entry)
      return [] if recorded.static.sort == entry.static.sort

      ["  run rake \"misses[,static]\", which runs static changes, and commit #{PATH}"]
    end

    # The lines that say how the measured +entry+ differs from the +recorded+
    # one, since a measurement can differ on a computer that the person
    # running rake misses doesn't have, such as CI's.
    private def differences(recorded, entry)
      [
        ["  measured, and not in the record:", entry.beyond(recorded)],
        ["  in the record, and not measured:", recorded.beyond(entry)],
        ["  test files measured, and not in the record:", entry.tests - recorded.tests],
        ["  test files in the record, and not measured:", recorded.tests - entry.tests],
      ].reject { |_, items| items.empty? }.flat_map { |heading, items| [heading, *items.map { |item| "    #{JSON.generate(item)}" }] }
    end

    private def stale
      @gone.select { |path| @head.entries.key?(path) }.map do |path|
        "#{path} is gone from lib/, and #{PATH} still lists it; run rake misses, and commit #{PATH}"
      end
    end
  end
end

module Misses
  # The paths whose change can change what pym measures of lib/: lib/,
  # the tests, the bundle, the pins of Ruby and pym, and the code that
  # runs pym. A change to nothing else leaves the check nothing to do.
  MEASURED = %r{\A(?:lib/|test/|Gemfile\.lock\z|mise\.toml\z|tasks/(?:pym|misses)\.rb\z)}

  # The processes of tests that each of +runs+ verifications at the same
  # time runs, so that together they run the +processes+ of one, or one
  # each where there are fewer: the larger shares first.
  def self.shares(runs, processes: Pym.processes)
    each, more = processes.divmod(runs)
    (Array.new(more, each + 1) + Array.new(runs - more, each)).map { |share| [share, 1].max }
  end

  # The files of +files+ in groups of at most +lines+ lines each,
  # the longest first, by their lines under +root+; a longer file is a
  # group by itself.
  def self.shards(files, root, lines:)
    sizes = files.to_h { |path| [path, File.foreach(File.join(root, path)).count] }
    files.sort_by { |path| [-sizes[path], path] }.each_with_object([]) do |path, groups|
      group = groups.find { |each| each.sum { |member| sizes[member] } + sizes[path] <= lines }
      group ? group << path : groups << [path]
    end
  end

  # The time the check of a push in CI has (ci.yml's x86_64 Linux leg),
  # and what verifying a file is guessed to take on that leg's runner.
  # Twenty minutes of the step keep the leg within the time the slowest
  # leg took in each of trunk's 25 green runs before 2026-12-16, which
  # finished 26 to 66 minutes after it; the step starts this budget after
  # it has fetched git's history. The guess is from ubuntu-24.04 on
  # 2026-12-16, with pym 0.1.6: the tests' first run over all of lib/
  # took 55 seconds, shared_mime_info.rb (106 lines) 46 in all,
  # runtimes.rb (416) 118, and linkage.rb (555, with 59 changes in code
  # that runs as it loads) 826. A file's time follows those changes more
  # than its lines, so the guess takes the heaviest file's rate, which
  # skips a file that would have fitted rather than start one the
  # deadline stops.
  class Budget
    # Seconds for the whole check, the green rabbit test included.
    SECONDS = 1140
    # Seconds a verification of one file takes before its changes run:
    # setting up the bundle, and the tests' first run.
    FILE = 45
    # Seconds the changes of one line of lib/ take, at linkage.rb's rate.
    LINE = 1.5

    # When the time ends, on the clock the budget reads, which is +clock+.
    attr_reader :deadline, :clock

    # +clock+ answers the time in seconds; the budget ends +seconds+ after
    # now.
    def initialize(seconds: SECONDS, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      @clock = clock
      @deadline = clock.call + seconds
    end

    # Whether verifying the file at +path+ under +root+ fits the time left,
    # by the guess.
    def fits?(path, root) = @clock.call + FILE + (LINE * File.foreach(File.join(root, path)).count) <= @deadline

    # What a verification is limited to, as Pym::Verification#run takes it.
    def limits = { deadline:, clock: }

    # The budget of a check that verifies every file it chooses, however
    # long that takes.
    UNLIMITED = Data.define do
      def fits?(_path, _root) = true
      def limits = {}
    end.new
  end

  # A copy of a checkout, in which a verification runs beside others. pym
  # writes its JSON log under reports/ in the folder it starts in, and
  # runs the tests there, so verifications that share a folder would
  # overwrite each other's log. The copy has the files git lists in the
  # working tree (tracked, and untracked but not ignored), as they are
  # there; .git, as a file with the path of the checkout's repository
  # (+git+), since tests read the repository with git; and .bundle, which
  # says where the gems are.
  module Copy
    # Copies +files+ of +root+, with .bundle, into +into+, which it empties
    # first and removes once the block, given the copy's path, ends.
    def self.within(root, files, git:, into:)
      FileUtils.rm_rf(into)
      [*files, ".bundle"].each do |file|
        from = File.join(root, file)
        next unless File.exist?(from)

        FileUtils.mkdir_p(File.dirname(File.join(into, file)))
        FileUtils.copy_entry(from, File.join(into, file), true)
      end
      File.write(File.join(into, ".git"), "gitdir: #{git}\n")
      yield into
    ensure
      FileUtils.rm_rf(into)
    end
  end

  # Verifications that run at the same time, +at_once+ at most, each in a
  # separate lane: a thread with a Copy of the checkout at +root+ (of
  # +files+, as git lists them, with the repository +git+) and its share
  # of the processes of one
  # verification (Misses.shares). Each lane takes the next path, the
  # longest file first, until none is left, so a lane that drew a short
  # file takes another while a long one runs.
  class Lanes
    def initialize(root:, files:, git:, at_once:)
      @root = root
      @files = files
      @git = git
      @at_once = at_once
    end

    # What +verify+ answers for each of +paths+, in no order. It gets the
    # path, and as root:, name:, and processes: the lane's copy, a name for
    # its log, and its share. The first that raises raises here, and the
    # other lanes end, each once its pym and its copy are gone.
    def run(paths, &verify)
      return [] if paths.empty?

      queue = Queue.new
      paths.sort_by { |path| [-File.foreach(File.join(@root, path)).count, path] }.each { |path| queue << path }
      queue.close
      done = Queue.new
      threads = Misses.shares([@at_once, paths.size].min).each_with_index.map do |processes, index|
        Thread.new { done << lane(index, queue, processes, verify) }
      end
      Array.new(threads.size) { done.pop.tap { |result| raise result if result.is_a?(Exception) } }.flatten(1)
    ensure
      threads&.each(&:kill)&.each(&:join)
    end

    private def lane(index, queue, processes, verify)
      Copy.within(@root, @files, git: @git, into: File.join(@root, "tmp", "misses", "copy-#{index}")) do |copy|
        results = []
        while (path = queue.pop)
          results << verify.call(path, root: copy, name: "full-#{index}", processes:)
        end
        results
      end
    rescue => e
      e
    end
  end

  # The check of the commits since a base (+check+, a FastCheck), and of
  # the working tree, in the repository at +root+, with pym (+tool+, a
  # Pym::Tool). Its logs go to tmp/misses. A check +without_static+ leaves out
  # every static change, so it holds each file's other misses to the
  # record and leaves the static ones the base lists as they are.
  class Check
    # How many files rake misses verifies at the same time. Each
    # verification runs its tests once, in one process, before it runs any
    # change, and runs its last changes in fewer processes than it has, so
    # verifications one after another leave most processors idle. Of 2, 3,
    # and 4 at a time, 4 took the least time
    # (docs/contributors/design/project-tools.md, "Several files at a
    # time").
    AT_ONCE = 4

    def initialize(root:, check:, tool: Pym::Tool.new(root:), without_static: false)
      @root = root
      @check = check
      @tool = tool
      @without_static = without_static
    end

    # The record at the base, or, at a base from before the record existed,
    # the record in the working tree, which the push that adds it brings.
    def base
      @base ||= (text = show("#{@check.base}:#{PATH}")) ? Record.parse(text) : head
    end

    # Whether a change since the base can change what pym measures of
    # lib/ (MEASURED).
    def measured? = @check.changed.any? { |path| path.match?(MEASURED) }

    # The record in the working tree.
    def head = @head ||= Record.parse(File.exist?(path) ? File.read(path) : nil)

    # The Ruby files of lib/, tracked or not, that are there.
    def present
      @present ||= checkout_files("lib").grep(/\.rb\z/).select { |file| File.file?(File.join(@root, file)) }.sort
    end

    # The Selection, after a green rabbit test over every file of lib/.
    def selection
      @selection ||= begin
        green = Pym::Verification.new(tool: @tool, root: @root, files: present, log: log("green"), green: true).run
        uncontrolled = green.misses.group_by(&:path).transform_values { |misses| misses.map(&:fingerprint) }
        Selection.new(changed: @check.changed, base:, head:, present:, uncontrolled:)
      end
    end

    # The files to verify in full, the surest first (Selection#prioritized),
    # each as soon as it is known: those the green rabbit test has no part
    # in (Selection#touched), while it runs over all of lib/ beside their
    # verifications, and the rest once it has ended.
    def chosen
      touched = Selection.new(changed: @check.changed, base:, head:, present:).touched
      Enumerator.new do |files|
        green = Thread.new { selection }
        green.report_on_exception = false
        touched.each { |file| files << file }
        (green.value.prioritized - touched).each { |file| files << file }
      ensure
        green&.kill&.join
      end
    end

    # The files to verify in full, in two sets: those the green rabbit test
    # has no part in (Selection#reached), while it runs over all of lib/
    # beside their verifications, and the rest once it has ended.
    def phases
      reached = Selection.new(changed: @check.changed, base:, head:, present:).reached
      Enumerator.new do |sets|
        green = Thread.new { selection }
        green.report_on_exception = false
        sets << reached
        sets << (green.value.prioritized - reached)
      ensure
        green&.kill&.join
      end
    end

    # The Judgment of the files of each of +sets+, each file settled as
    # judge_each settles it, +at_once+ at a time (Lanes). A set waits for
    # the one before it.
    def judge_together(sets, at_once: AT_ONCE)
      measured = {}
      misses = {}
      sets.each do |files|
        lanes(at_once).run(files) { |file, **where| settle(file, {}, **where) }.each do |entries, found|
          measured.merge!(entries)
          misses.merge!(found)
        end
      end
      Judgment.new(measured:, base:, head:, misses:, gone: selection.gone)
    end

    # The Judgment of +files+, verified in full in one run of every unit
    # test and settled, with +gone+ the files of the record no longer in
    # lib/.
    def judge(files, gone: selection.gone)
      run = settled(measure(files, Pym::TEST_FILES), Pym::TEST_FILES)
      Judgment.new(measured: run.entries, base:, head:, misses: run.misses, gone:)
    end

    # The Judgment of +files+, each verified in full in its turn with the
    # test files Controls leaves it, and again with every unit test when
    # those show it worse, since another test could have rejected one of
    # its static changes; and the files that +budget+ (a Budget) had no
    # time for: a file whose guessed time is past what is left, and one
    # whose verification ran past the budget and was stopped.
    def judge_each(files, budget: Budget::UNLIMITED)
      measured = {}
      misses = {}
      skipped = []
      files.each do |file|
        next skipped << file unless budget.fits?(file, @root)

        entries, found = settle(file, budget.limits)
        measured.merge!(entries)
        misses.merge!(found)
      rescue Pym::Late
        skipped << file
      end
      [Judgment.new(measured:, base:, head:, misses:, gone: selection.gone), skipped]
    end

    # Writes the record with what +judgment+ measured of each file that
    # got no worse, and without the files gone from lib/. Answers whether
    # that changed the file.
    def write(judgment)
      written = head.with(judgment.kept, gone: selection.gone).dump
      return false if File.exist?(path) && File.read(path) == written

      File.write(path, written)
      true
    end

    private def controls = @controls ||= Controls.new(changed: @check.changed, base:, root: @root)

    # Lanes in copies of the checkout as it is now. settle reads the base's
    # record and the Controls from every lane, so both are read first.
    private def lanes(at_once)
      base
      controls
      Lanes.new(root: @root, files: checkout_files, git: git("rev-parse", "--absolute-git-dir").strip, at_once:)
    end

    # The statuses pym gives a change whose run doesn't tell what its tests
    # do with it: Timeout, past its time limit, which a busy computer can
    # cause as surely as a change that never ends, and RuntimeError, whose
    # process ended before its tests did.
    UNSURE = %w[Timeout RuntimeError].freeze

    # The entries and misses of the run of +file+ that stands, settled.
    # The run with its controls is settled before its count is held to the
    # base's, since a change a busy computer ended unsure can be a miss
    # that only another test file rejects.
    private def settle(file, limits, **where)
      tests = controls.of(file)
      run = settled(measure([file], tests, limits, **where), tests, limits, **where)
      unless tests == Pym::TEST_FILES || run.entries.fetch(file).misses.size <= base[file].misses.size
        tests = Pym::TEST_FILES
        run = settled(measure([file], tests, limits, **where), tests, limits, **where)
      end
      [run.entries, run.misses]
    end

    # +run+, of the files it has entries for with +tests+, with each change
    # it ended unsure that the base doesn't list as unsure (Entry#doubted)
    # as a run of those files with longer time limits has it. A busy
    # computer slows a change past its limit as surely as a change that
    # never ends, so every check judges such a change by its status in a
    # run with longer limits, however busy its computer was. The record
    # lists each change that such a run ended unsure too, so a change that
    # never ends costs a second run only until the base lists it.
    private def settled(run, tests, limits = {}, **where)
      doubted = run.entries.to_h { |file, entry| [file, entry.doubted(base[file])] }.reject { |_, changes| changes.empty? }
      return run if doubted.empty?

      again = measure(doubted.keys, tests, limits, longer_limits: true, **where)
      entries = doubted.to_h { |file, changes| [file, run.entries.fetch(file).with_settled(changes, again.entries.fetch(file))] }
      misses = doubted.to_h { |file, changes| [file, run.misses.fetch(file, []) + again.misses.fetch(file, []).select { |miss| changes.include?(miss.fingerprint.drop(1)) }] }
      run.with(entries: run.entries.merge(entries), misses: run.misses.merge(misses))
    end

    # Verifies +files+ in full with pym started in the folder +root+, which
    # holds the code and the tests, and its log in tmp/misses/NAME.txt, in
    # +processes+ processes, or as many as pym runs by default, and with
    # Pym::Verification::LONGER_LIMITS when +longer_limits+.
    private def measure(files, tests, limits = {}, root: @root, name: "full", processes: nil, longer_limits: false)
      return Run.new(entries: {}, misses: {}, report: Pym::Report.new({})) if files.empty?

      log = Pym::Verification.new(tool: @tool, root:, files:, log: log(name), tests:, ignore_static: @without_static, processes:, longer_limits:).run(**limits)
      json = JSON.parse(File.read(File.join(root, "reports", "mutation", "mutation.json")))
      report = Pym::Report.new(json)
      entries = Measurement.new(log:, files:, json:).entries.to_h { |path, entry| [path, entry.with(unsure: report.changes(path, *UNSURE).sort).with_left_out(base[path], report.changes(path, "Ignored"))] }
      Run.new(entries:, misses: log.misses.group_by(&:path), report:)
    end

    private def path = File.join(@root, PATH)

    private def log(name) = File.join(@root, "tmp", "misses", "#{name}.txt")

    private def show(object)
      out, _err, status = Open3.capture3("git", "show", object, chdir: @root)
      out if status.success?
    end

    # The files git lists under +paths+, or in the whole checkout: tracked,
    # and untracked but not ignored.
    private def checkout_files(*paths)
      git("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *paths).split("\0").uniq
    end

    private def git(*arguments)
      out, err, status = Open3.capture3("git", *arguments, chdir: @root)
      raise Pym::Error, "git #{arguments.join(' ')} failed: #{err}" unless status.success?

      out
    end
  end
end

if $PROGRAM_NAME == __FILE__
  require_relative "fast_check"

  # CI's steps. check judges the commits since BASE as rake misses does,
  # but one file at a time, within Misses::Budget, the surest files first,
  # names each file it had
  # no time for, and writes nothing (ci.yml's x86_64 Linux leg); schedule writes to
  # GITHUB_OUTPUT every file of lib/ in groups of at most LINES lines
  # (shards, a JSON array of lines of paths), and verify verifies FILES in
  # full and holds them to the record at BASE (misses.yml).
  command, base, *files = ARGV
  unless %w[check schedule verify].include?(command) && base
    abort "usage: ruby tasks/misses.rb check BASE, ruby tasks/misses.rb schedule LINES, or ruby tasks/misses.rb verify BASE FILE..."
  end

  budget = Misses::Budget.new
  root = Dir.pwd
  error = ENV["GITHUB_ACTIONS"] ? "::error::" : ""
  begin
    if command == "schedule"
      check = Misses::Check.new(root:, check: FastCheck.new(root:, base: "HEAD"))
      shards = Misses.shards(check.present, root, lines: Integer(base)).map { |group| group.join(" ") }
      puts "#{shards.size} group(s): #{shards.join(' | ')}"
      File.write(ENV.fetch("GITHUB_OUTPUT"), "shards=#{JSON.generate(shards)}\n", mode: "a") if ENV["GITHUB_OUTPUT"]
      exit
    end
    check = Misses::Check.new(root:, check: FastCheck.new(root:, base:))
    failures = if command == "verify"
      check.judge(files, gone: []).failures
    elsif check.measured?
      selected = check.chosen.lazy.map { |file| file.tap { puts "Verifying #{file} in full, if the step has time for it" } }
      judgment, skipped = check.judge_each(selected, budget:)
      unverified = skipped.map { |file| "#{file} wasn't verified on this push, for want of the step's time; misses.yml verifies it each day" }
      unverified.each { |line| puts "#{ENV['GITHUB_ACTIONS'] ? '::notice::' : ''}#{line}" }
      File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), unverified.map { |line| "- #{line}\n" }.join, mode: "a") if ENV["GITHUB_STEP_SUMMARY"] && !unverified.empty?
      judgment.failures
    else
      puts "Nothing the commits since #{base} change can change what pym measures of lib/"
      []
    end
  rescue FastCheck::Error, Pym::Error => e
    abort "#{error}#{e.message}"
  end
  failures.each { |failure| puts failure.start_with?(" ") ? failure : "#{error}#{failure}" }
  exit(failures.empty? ? 0 : 1)
end
