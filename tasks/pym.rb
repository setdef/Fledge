# frozen_string_literal: true

require "bundler"
require "digest"
require "etc"
require "fileutils"
require "rbconfig"
require "rubygems/package"
require_relative "process_tree"

# pym, the command of setdef/PokaYokeMutation, which finds each change to
# a file of lib/ that no unit test runs, or that every unit test passes
# (a miss, in pym's words). mise installs its platform gem at the release
# mise.toml pins, and FLEDGE_PYM holds the gem's path; no Gemfile lists it, and
# pym runs the tests on the Ruby that starts it, inside Fledge's bundle.
module Pym
  # Raised when this computer has no gem of pym's to run, or pym can't
  # finish a verification.
  class Error < StandardError; end

  # Raised when a verification runs past the time it was given, and was
  # stopped.
  class Late < Error; end

  # The unit tests pym runs: every test file but the integration tier's
  # (tasks/test_tiers.rb) and the fixtures', which test the fixtures' apps.
  TEST_FILES = %w[test/**/*_test.rb !test/integration/**/* !test/fixtures/**/*].freeze

  # How many processes of tests pym runs in a verification it isn't told
  # the number for, on a computer with +processors+: every processor of a
  # computer with 4 or fewer, and all but one of a computer with more
  # (pym's reference, "concurrency", at v0.2.7).
  def self.processes(processors: Etc.nprocessors) = (processors <= 4) ? processors : processors - 1

  # The gem of pym's at the path +gem+, unpacked under +root+'s tmp/pym, and
  # the command that starts it.
  class Tool
    def initialize(root:, gem: ENV.fetch("FLEDGE_PYM", ""))
      @root = root
      @gem = gem
      @unpacking = Mutex.new
    end

    # The command that runs pym with +arguments+ on the Ruby running this
    # code, which is the one mise.toml pins and Fledge's bundle is
    # installed for. pym's executable finds the app its gem carries beside
    # itself, so the gem is unpacked rather than installed.
    def command(*arguments)
      folder = unpacked
      [RbConfig.ruby, "-I", File.join(folder, "lib"), File.join(folder, "exe", "pym"), *arguments]
    end

    # The variables pym's processes need beyond this process's: the PATH
    # the tests are to see (test/test_helper.rb reads it back).
    #
    # pym is an app Fledge built, and Fledge's launcher puts the app's
    # Ruby first on PATH (runtime/launcher/bundler.c). pym hands that PATH
    # on to the processes that run the tests, so a test that starts ruby
    # or bundle by name, or restores the environment from before Bundler,
    # would start pym's Ruby in place of Fledge's.
    #
    # GITHUB_STEP_SUMMARY is unset for them: pym runs the tests many times
    # over, and the tests that write a summary would bury the check's
    # lines in CI's step summary under hundreds of their own.
    def environment = { "FLEDGE_TESTS_PATH" => ENV.fetch("PATH", ""), "GITHUB_STEP_SUMMARY" => nil }

    private def unpacked
      raise Error, "no gem of pym's to run: FLEDGE_PYM is empty, as on a computer that pym's releases have no gem for, such as an Intel Mac; mise installs it where it can (mise.toml, http:pym)" if @gem.empty?
      raise Error, "no gem of pym's at #{@gem}; mise install puts it there" unless File.file?(@gem)

      folder = File.join(@root, "tmp", "pym", Digest::SHA256.file(@gem).hexdigest[0, 16])
      # The green rabbit test's thread and a verification ask together, and
      # two unpackings would remove each other's partial folder.
      @unpacking.synchronize do
        unless File.directory?(folder)
          partial = "#{folder}.partial"
          FileUtils.rm_rf(partial)
          Gem::Package.new(@gem).extract_files(partial)
          File.rename(partial, folder)
        end
      end
      folder
    end
  end

  # One run of pym verify over +files+ (paths of lib/ relative to +root+),
  # with the test files +tests+ (file patterns), whose clear-text log goes
  # to +log+. With +green+, pym stops after it has run the tests once on
  # the unchanged code, and finds only the changes that no test runs;
  # without it, it runs each other change through the tests that run its
  # code, which takes far longer. With +ignore_static+, pym runs through no
  # test the changes in code that runs once, as its file loads, each of which
  # takes a process that loads every test, 30 to 65 seconds, except those
  # whose code a test also runs (docs/contributors/design/project-tools.md,
  # "What rake misses leaves out"). With +processes+, pym runs that many
  # processes of tests at once, in place of Pym.processes. With
  # +longer_limits+, pym gives each change LONGER_LIMITS before it ends
  # the change's tests with Timeout.
  class Verification
    # Five times what a change's tests took in the green rabbit test, and
    # 30 seconds, where pym gives 1.5 times and 5 seconds by default (pym's
    # reference, "timeout-ms", at v0.2.7). On an x86_64 Linux computer on
    # 2026-12-19, changes of runtime_contents.rb whose tests took 5.2 to
    # 5.7 seconds in most runs ran past the default's 8.5 in a run where the
    # computer's load rose from 11 to 21; these give them 41.
    LONGER_LIMITS = %w[--timeout-factor 5 --timeout-ms 30000].freeze

    # What pym's exit statuses mean for a run that has written its log:
    # 0 and 1 both finished it, since no andon rate is set.
    FINISHED = [0, 1].freeze

    def initialize(tool:, root:, files:, log:, green: false, tests: TEST_FILES, ignore_static: false, processes: nil, longer_limits: false)
      @tool = tool
      @root = root
      @files = files
      @log = log
      @green = green
      @tests = tests
      @ignore_static = ignore_static
      @processes = processes
      @longer_limits = longer_limits
    end

    # The words after pym that ask for this verification.
    def arguments
      [
        "verify",
        "--no-color",
        "--reporters",
        @green ? "clear-text" : "clear-text,json",
        *(@green ? ["--green-rabbit-test-only"] : []),
        *@tests.flat_map { |pattern| ["--minitest.test-files", pattern] },
        *(@ignore_static ? ["--ignore-static"] : []),
        *(@processes ? ["--concurrency", @processes.to_s] : []),
        *(@longer_limits ? LONGER_LIMITS : []),
        "--scope",
        *@files,
      ]
    end

    # How many seconds pym has to end after TERM, before KILL: it takes up
    # to 30 to delete its folders when a signal stops it.
    GRACE = 30

    # Runs pym, with standard error on this process's, and answers the
    # Log it wrote. Raises Error when pym can't finish, and Late when
    # +deadline+ (a time on +clock+) passes first, once pym and everything
    # it started have ended. pym runs in a process group of its own, where
    # Ctrl-C at a terminal can't reach it, so an exception raised while it
    # runs, such as Interrupt, ends it before it goes on. pym gets the
    # environment from before Bundler in place of this process's, which
    # Bundler.with_original_env would swap for every thread at once, while
    # another thread starts or waits on another verification.
    def run(deadline: nil, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      FileUtils.mkdir_p(File.dirname(@log))
      pid = ProcessTree.spawn(Bundler.original_env.merge(@tool.environment), *@tool.command(*arguments), unsetenv_others: true, chdir: @root, out: @log)
      status = begin
        wait(pid, deadline, clock)
      ensure
        ProcessTree.stop([pid], grace: GRACE)
      end
      raise Error, "pym couldn't finish the verification of #{@files.size} file(s) (exit status #{status.exitstatus.inspect}); its messages are above" unless FINISHED.include?(status.exitstatus)

      Log.new(File.read(@log, encoding: Encoding::UTF_8))
    end

    private def wait(pid, deadline, clock)
      return Process.wait2(pid).last unless deadline

      loop do
        _, status = Process.wait2(pid, Process::WNOHANG)
        return status if status
        break if clock.call >= deadline

        sleep 1
      end
      ProcessTree.stop([pid], grace: GRACE)
      raise Late, "pym ran past its time on #{@files.join(' ')}, and was stopped"
    end
  end

  # A change to a file in scope that the tests missed, as pym's clear-text
  # log lists it: its +status+ (NoControls, when no test runs the code;
  # FalselyAccepted, when every test that runs it passes), the language
  # construct pym changed, where, and the +code+ and its +change+, the
  # lines pym shows of each. +static+ is whether the change is in code
  # that runs once, as its file loads, which pym runs through every test.
  Miss = Data.define(:path, :line, :column, :status, :construct, :code, :change, :static) do
    def initialize(static: false, **fields) = super
    # What tells this miss from the others of its file, with no line
    # number, so that an edit elsewhere in the file leaves it as it is:
    # the status, the construct, and the first line of the code and of
    # its change.
    def fingerprint = [status, construct, code.first.to_s.strip, change.first.to_s.strip]

    # Where it is, and what it is, for a person to find it.
    def to_s = "#{path}:#{line}:#{column}: [#{status}] #{construct}: #{code.first.to_s.strip} => #{change.first.to_s.strip}"
  end

  # pym's clear-text log, which lists each miss as its documentation
  # gives it (docs/reference/reporters-and-logs.md, clear-text, at v0.1.6):
  # "[Status] Construct", then "path:line:column", then the code's lines
  # after "-   ", the change's after "+   ", then any lines of controls,
  # then an empty line. A miss in static code names no controls: it says
  # that pym ran it through every poka-yoke. The log of a verification that stops after the
  # green rabbit test lists the changes no test runs the same way.
  class Log
    HEAD = /\A\[(NoControls|FalselyAccepted)\] (\w+)\z/
    WHERE = /\A(.+):(\d+):(\d+)\z/
    STATIC = "Ran this red rabbit through every poka-yoke."

    def initialize(text)
      @lines = text.lines(chomp: true)
    end

    # Every miss, in the log's order.
    def misses
      @lines.each_index.filter_map { |index| miss_at(index) }
    end

    private def miss_at(index)
      status, construct = @lines[index].match(HEAD)&.captures
      path, line, column = @lines[index + 1].to_s.match(WHERE)&.captures
      return unless status && path

      body = @lines[(index + 2)..].take_while { |text| !text.empty? }
      Miss.new(path:, line: Integer(line), column: Integer(column), status:, construct:, code: quoted(body, "-"), change: quoted(body, "+"), static: body.include?(STATIC))
    end

    private def quoted(body, sign) = body.grep(/\A#{Regexp.escape(sign)}   /).map { |text| text.delete_prefix("#{sign}   ") }
  end

  # pym's JSON log of a verification that ran changes (docs/reference/
  # reporters-and-logs.md, json, at v0.2.7): each file's source, and each
  # change pym made there, with its status in the schema's words (Killed,
  # Survived, NoCoverage, Timeout, Ignored, ...), where it starts and ends,
  # and the code it puts in between.
  class Report
    def initialize(json)
      @json = json
    end

    # What the clear-text log shows of each change in the file at +path+
    # that pym gave one of +statuses+, whether or not that log lists the
    # change: its construct, and the first line of its code and of the code
    # with the change, as Miss#fingerprint has them after the status.
    def changes(path, *statuses)
      file = @json.dig("files", path) or return []
      file.fetch("mutants").select { |change| statuses.include?(change["status"]) }.map { |change| shown(change, file.fetch("source").lines) }
    end

    private def shown(change, lines)
      from, to = change.fetch("location").values_at("start", "end")
      code = lines[(from["line"] - 1)..(to["line"] - 1)]
      changed = units(code.first, 0, from["column"] - 1) + change.fetch("replacement") + units(code.last, to["column"] - 1)
      [change.fetch("mutatorName"), first_line(code.join), first_line(changed)]
    end

    private def first_line(text) = text.split(/\r?\n/).reject(&:empty?).first.to_s.strip

    # pym counts a column in UTF-16's two-byte units, not in characters
    # (its RedRabbitExcerpt and CodeUnits, at v0.2.7).
    private def units(text, from, count = nil)
      wide = text.encode(Encoding::UTF_16LE)
      String(count ? wide.byteslice(from * 2, count * 2) : wide.byteslice((from * 2)..)).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8)
    end
  end
end
