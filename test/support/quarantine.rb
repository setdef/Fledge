# frozen_string_literal: true

require "minitest"

# Quarantine for one assertion whose failure has a cause nobody knows yet,
# and that has been seen on one platform only (CONTRIBUTING.md, "Fix or
# quarantine a flaky test right away"). A quarantined test is no skip: it
# runs to the assertion, and every other assertion in it still fails the
# run. Only a failure of the quarantined assertion, on its platform, is
# set aside. Minitest then reports the test as Quarantined ("Q" in the
# progress), prints it in the summary, and in a GitHub Actions job also
# raises an annotation, and the run ends as it does when every test passes.
#
#   class FooTest < Minitest::Test
#     include Quarantine
#
#     def test_foo
#       # Why it is quarantined, the issue, and what ends it.
#       quarantined(issue: 123, on: "aarch64-mingw-ucrt") do
#         assert something_odd
#       end
#     end
#   end
module Quarantine
  # The result of an assertion in quarantine, which Minitest reports and
  # does not count as a failure.
  class Quarantined < Minitest::Assertion
    # The number of the issue in setdef/Fledge that records the reason.
    attr_reader :issue

    def initialize(message, issue)
      super(message)
      @issue = issue
    end

    def result_label
      "Quarantined"
    end
  end

  # What Minitest's reporters do with Quarantined: it leaves the run
  # passing, and a job on GitHub Actions gets an annotation for each.
  module Reporting
    ANNOTATION = "::warning title=Quarantined test::%s#%s is quarantined for setdef/Fledge#%d: %s"

    def passed?
      results.all? { |result| result.skipped? || result.failure.is_a?(Quarantined) }
    end

    def report
      super
      return unless ENV["GITHUB_ACTIONS"]

      results.each do |result|
        failure = result.failure
        next unless failure.is_a?(Quarantined)

        io.puts format(ANNOTATION, result.class_name, result.name, failure.issue, failure.message.lines.first.chomp)
      end
    end
  end
  Minitest::StatisticsReporter.prepend(Reporting)

  # Runs the block, which holds the quarantined assertion alone, and
  # sets its failure aside as Quarantined when this computer's Ruby
  # platform (+here+) is the one the failure was seen on (+on+). On
  # another platform, and for a skip or an error, it fails as it would
  # without the block.
  private def quarantined(issue:, on:, here: Gem::Platform.local.to_s)
    yield
  rescue Minitest::Assertion => failure
    raise unless failure.instance_of?(Minitest::Assertion) && here == on

    quarantined = Quarantined.new("#{failure.message}\nQuarantined for setdef/Fledge##{issue}, where it was seen on #{on} only.", issue)
    quarantined.set_backtrace(failure.backtrace)
    raise quarantined
  end
end
