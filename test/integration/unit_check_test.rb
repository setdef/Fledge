# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/fast_check"
require_relative "../../tasks/test_passes"
require_relative "../../tasks/unit_check"
require "open3"
require "stringio"

# Whether the check before a push reuses only the passes of unit test
# files that a change can't have made wrong (tasks/unit_check.rb,
# tasks/test_passes.rb): in a repository of its own, after every file has
# passed through the check's step and been recorded, each change below is
# made, and every file whose tests fail after it, in a run of them all,
# must be one the check runs again. The files reach their code as Fledge's
# unit tests do: through a cache that the first test to ask fills, which
# rake test's one process shares between files; through data they read;
# through git, run in the repository; and through Ruby compiling every
# file of a folder, without loading it.
class UnitCheckTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  # A file no integration test reads, whose name the integration tests
  # may not hold (test/integration/integration_reads_test.rb).
  RULES = FastCheck::UNREAD.find { |entry| entry.end_with?(".md") }
  SHOP = <<~RUBY
    require "yaml"

    module Shop
      def self.prices = @prices ||= compute

      def self.compute = { "tea" => 3 }

      def self.total(items) = items.sum { |item| prices.fetch(item) }

      def self.rate = YAML.safe_load_file(File.expand_path("../config.yml", __dir__)).fetch("rate")

      def self.unused = 1

      def self.discount = 0
    end
  RUBY
  # Each test file, by its name, and its test.
  TESTS = {
    "cache_first" => 'assert_equal 3, Shop.prices.fetch("tea")',
    "cache_second" => "assert_equal 6, Shop.total(%w[tea tea])",
    "rate" => "assert_equal 2, Shop.rate",
    "plain" => "assert_equal 1, Shop.unused",
    "rules" => "assert_includes File.read(File.expand_path('../#{RULES}', __dir__)), 'trunk'",
    "eol" => "refute_match %r{w/crlf}, IO.popen(%w[git ls-files --eol], chdir: File.expand_path('..', __dir__), &:read)",
    "warnings" => <<~RUBY,
      root = File.expand_path("..", __dir__)
          warned = Dir.glob("lib/**/*.rb", base: root).select do |path|
            verbose, stderr, $VERBOSE, $stderr = $VERBOSE, $stderr, true, StringIO.new
            RubyVM::InstructionSequence.compile_file(File.join(root, path))
            !$stderr.string.empty?
          ensure
            $VERBOSE, $stderr = verbose, stderr
          end
          assert_empty warned
    RUBY
  }.freeze

  def setup
    skip "this Ruby can't fork, so the check runs every unit test here" unless UnitCheck.possible?(ROOT)
    @repo = File.join(File.realpath(Dir.mktmpdir), "repo")
    FileUtils.cp_r(UnitCheckTest.recorded, @repo)
  end

  def teardown
    FileUtils.rm_rf(File.dirname(@repo)) if @repo
  end

  # A repository with every file's pass recorded, once for the run.
  def self.recorded
    # require_relative loads a file by its real path, which on macOS is
    # under /private/var where Dir.mktmpdir names /var.
    @recorded ||= File.join(File.realpath(Dir.mktmpdir), "repo").tap do |repo|
      Minitest.after_run { FileUtils.rm_rf(File.dirname(repo)) }
      write(repo, ".gitignore" => "/tmp/\n", "config.yml" => "rate: 2\n", RULES => "Push to trunk.\n", "lib/shop.rb" => SHOP, **TESTS.to_h { |name, body| ["test/#{name}_test.rb", test_file(name, body)] })
      _, status = Open3.capture2e("git", "init", "-q", chdir: repo)
      raise "git init failed" unless status.success? && Open3.capture2e("git", "add", "--all", chdir: repo).last.success?

      passed = UnitCheck.passes(repo).then { |record| [record, record.files] }.then { |record, before| record.record(step(repo, record), before:) && record }
      raise "the files' first run recorded nothing" unless passed && failing(repo).empty?
    end
  end

  def self.test_file(name, body)
    "require #{File.join(ROOT, 'test', 'test_helper').inspect}\nrequire_relative \"../lib/shop\"\nrequire \"stringio\"\n\n" \
      "class #{name.split('_').map(&:capitalize).join}Test < Minitest::Test\n  def test_it\n    #{body}\n  end\nend\n"
  end

  def self.write(repo, files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(repo, path)))
      File.write(File.join(repo, path), content)
    end
  end

  # Runs the files whose pass +passes+ says doesn't hold through the
  # check's step, from Fledge's checkout as the check runs it, and answers
  # the folder their use of code is in.
  def self.step(repo, passes)
    Dir.mktmpdir.tap do |used|
      Minitest.after_run { FileUtils.rm_rf(used) }
      Dir.chdir(ROOT) { ParallelRuns.new(out: StringIO.new, grouped: false).run_lanes([UnitCheck.new(root: repo, passes:, used_code: used).jobs]) }
    end
  end

  # The test files whose tests fail in a run of every file.
  def self.failing(repo)
    TestTiers.files(:unit, repo) - TestPasses::Use.new(step(repo, TestPasses.new(root: repo, store: "tmp/none.json", environment: "none"))).passed
  end

  # The files the check runs again after +change+, which every file whose
  # tests now fail is among.
  def rerun_after(change)
    change.each { |path, edit| File.write(File.join(@repo, path), edit.call(File.read(File.join(@repo, path)))) }
    chosen = UnitCheck.new(root: @repo, passes: UnitCheck.passes(@repo), used_code: nil).files
    failing = UnitCheckTest.failing(@repo)

    refute_empty failing, "the change breaks no test, so it proves nothing"
    assert_empty failing - chosen, "the check reuses the pass of a file whose tests now fail"
    chosen
  end

  def test_nothing_changed_runs_no_file
    check = UnitCheck.new(root: @repo, passes: UnitCheck.passes(@repo), used_code: nil)

    assert_equal [[], TESTS.keys.map { |name| "test/#{name}_test.rb" }.sort], [check.files, check.reused]
  end

  # In one process, the second of the two files would take the prices
  # the first computed, and its record would leave compute out.
  def test_an_edit_inside_a_method_that_fills_a_cache_runs_every_file_that_used_the_cache
    chosen = rerun_after("lib/shop.rb" => -> (text) { text.sub('{ "tea" => 3 }', '{ "tea" => 4 }') })

    assert_includes chosen, "test/cache_second_test.rb"
    refute_includes chosen, "test/plain_test.rb"
  end

  def test_an_edit_to_data_a_test_reads_runs_it
    assert_includes rerun_after("config.yml" => -> (_) { "rate: 5\n" }), "test/rate_test.rb"
  end

  def test_an_edit_to_a_file_no_integration_test_reads_runs_the_unit_test_that_reads_it
    assert_includes rerun_after(RULES => -> (_) { "Push to main.\n" }), "test/rules_test.rb"
  end

  # The digests of Ruby's tokens leave line endings out, and git reads
  # every file's bytes.
  def test_line_endings_changed_in_code_run_the_file_that_reads_them_through_git
    chosen = rerun_after("lib/shop.rb" => -> (text) { text.gsub("\n", "\r\n") })

    assert_includes chosen, "test/eol_test.rb"
    refute_includes chosen, "test/plain_test.rb"
  end

  # Ruby warns of the variable only as it compiles the file, which the
  # test that warned of nothing didn't load, and no test runs the method.
  def test_a_warning_inside_a_method_no_test_runs_runs_the_file_that_compiles_every_file
    chosen = rerun_after("lib/shop.rb" => -> (text) { text.sub("def self.discount = 0", "def self.discount = (spare = 0)") })

    assert_includes chosen, "test/warnings_test.rb"
    refute_includes chosen, "test/plain_test.rb"
  end

  def test_an_edit_inside_a_method_runs_the_files_that_ran_it
    chosen = rerun_after("lib/shop.rb" => -> (text) { text.sub("def self.unused = 1", "def self.unused = 2") })

    assert_includes chosen, "test/plain_test.rb"
    refute_includes chosen, "test/cache_first_test.rb"
  end
end
