# frozen_string_literal: true

require "json"
require "minitest"
require_relative "used_code"

# A Minitest plugin that tells the record of used code
# (tasks/used_code.rb) which test file holds each test, and notes how
# many tests each file has, how each test ended, and what each skip said, so that the check
# before a push (tasks/integration_passes.rb) knows which files passed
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

    # Writes what ran before the test under no test file, and sets
    # FLEDGE_USED_CODE_TEST to the test's file for what runs next.
    def prerecord(klass, _name)
      UsedCode.flush
      ENV[UsedCode::TEST] = UsedCodeReporter.file(klass)
    end

    # Writes what the test ran under its file, and notes how it ended.
    def record(result)
      UsedCode.flush
      ENV.delete(UsedCode::TEST)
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
