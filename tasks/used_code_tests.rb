# frozen_string_literal: true

require "json"
require "minitest"
require_relative "used_code"

# A Minitest plugin that tells the record of used code
# (tasks/used_code.rb) which test file holds each test, and notes how
# many tests each file has, how each test ended, and what each skip said, so that the check
# before a push (tasks/test_passes.rb) knows which files passed
# whole. The check's integration step names it first among the files
# rake test:integration loads (tasks/integration_check.rb), so that it
# loads in a process that runs tests and in no other. What
# a process runs outside any test, such as loading the test files, is
# written under no test file, and counts for every file the process ran.
module Minitest
  # The reporter the plugin adds.
  class UsedCodeReporter < AbstractReporter
    # Notes how many tests each test file has.
    def start
      Runnable.runnables.each do |runnable|
        count = runnable.runnable_methods.size
        file = UsedCodeReporter.file(runnable)
        UsedCode.note("tests #{count} #{file}") if file && count.positive?
      end
    end

    # When the test is another file's than the test before it, writes
    # what ran since that file's first test under that file, or what ran
    # before any test under none, and sets FLEDGE_USED_CODE_TEST to the
    # test's file for what runs next. A pass is kept for a file, so a part
    # for each file, not each test, holds all the record needs: in a
    # process for each unit test file (tasks/file_forks.rb), a part for
    # each of 2,401 tests took 63 MB and 9 seconds of a 56-second run.
    def prerecord(klass, _name)
      file = UsedCodeReporter.file(klass)
      return if file == ENV[UsedCode::TEST]

      UsedCode.flush
      ENV[UsedCode::TEST] = file
    end

    # Notes how the test ended.
    def record(result)
      status = (result.passed? || result.skipped?) ? "passed" : "failed"
      file = UsedCodeReporter.file(result.klass)
      return unless file

      UsedCode.note("result #{status} #{file}")
      UsedCode.note("skipped #{JSON.generate([file, result.failure.message])}") if result.skipped?
    end

    # The file, relative to the repository, that defines the test class
    # +klass+ (a class or its name), or nil for one without a name.
    def self.file(klass)
      name = klass.is_a?(String) ? klass : klass.name
      path = name && Object.const_source_location(name)&.first
      path&.delete_prefix(File.join(ENV.fetch(UsedCode::ROOT), ""))
    end
  end

  # Minitest calls this for the plugin named used_code. Tests that a
  # test runs in a process of their own count as that test's, so the
  # plugin keys nothing in a process that a test started.
  def self.plugin_used_code_init(_options)
    reporter << UsedCodeReporter.new if UsedCode.started? && !ENV.key?(UsedCode::TEST)
  end

  register_plugin "used_code"
end
