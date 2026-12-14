# frozen_string_literal: true

require "json"

# What the tests of tasks/mutation.rb stand Stryker (for Ruby) in with: a
# report as Stryker writes it, and a Stryker that writes one.
module MutationFakes
  SOURCE = "def rate(total)\n  (total >= 100) ? 10 : 0\nend\n"

  # The JSON of a report that lists each file of +by_file+ (a path, and its
  # mutants' statuses, each with a reason or none), every mutant on the
  # second line of SOURCE.
  def self.report(by_file)
    files = by_file.transform_values do |statuses|
      mutants = statuses.map do |status, reason|
        {
"mutatorName" => "EqualityOperator",
"replacement" => "total > 100",
"status" => status,
"statusReason" => reason,
"location" => { "start" => { "line" => 2, "column" => 4 }, "end" => { "line" => 2, "column" => 16 } },
}.compact
      end
      { "language" => "ruby", "source" => SOURCE, "mutants" => mutants }
    end
    JSON.generate("schemaVersion" => "1.0", "files" => files)
  end

  # A Stryker that answers the JSON it is given, and keeps what it was
  # asked.
  class Stryker
    attr_reader :calls

    def initialize(json)
      @json = json
      @calls = []
    end

    def version = "9.9.9"

    def call(files, tests:, out:, concurrency: nil)
      @calls << { files:, tests:, out:, concurrency: }
      FileUtils.mkdir_p(File.dirname(out))
      File.write(out, @json)
      out
    end
  end
end
