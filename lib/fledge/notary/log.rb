# frozen_string_literal: true

require "json"

module Fledge
  class Notary
    class Log # :nodoc:
      def self.read(json)
        said = JSON.parse(json) # : Hash[String, String | Array[Hash[String, String]]]
        summary, issues = said.values_at("statusSummary", "issues")
        new(summary: summary.is_a?(String) ? summary : nil, issues: issues.is_a?(Array) ? issues : [])
      rescue JSON::ParserError
        new(summary: nil, issues: [])
      end

      def initialize(summary:, issues:)
        @summary = summary
        @issues = issues
      end

      def issues
        [@summary, *@issues.map { |issue| line(issue) }].compact
      end

      # Apple looks inside an archive, and fledge signs no code in one but a
      # gem's .gem file.
      def advice(folder)
        archives = folder ? errors.filter_map { |path| archive_of(path, folder) }.uniq : [] # : Array[String]
        return [] if archives.empty?

        [
          "Apple looks inside an archive that the app holds, and fledge doesn't sign the code there: #{archives.join(', ')}. " \
            "If the app doesn't need it, leave it out of the project. Otherwise unpack it, sign each file of code in it with " \
            "codesign --force --options runtime --timestamp --sign IDENTITY FILE, where IDENTITY is what you give --sign, and pack it again. " \
            "If a gem has it, do that in a copy of the gem, which your Gemfile takes with path:. Then build again.",
        ]
      end

      private def line(issue)
        ["  #{issue['severity']}: #{issue['path']}: #{issue['message']}", issue["docUrl"]].compact.join(" ")
      end

      private def errors
        @issues.select { |issue| issue["severity"] == "error" }.map { |issue| issue["path"].to_s }
      end

      # An issue's path begins with the name of what was submitted, and goes on
      # inside an archive.
      private def archive_of(path, folder)
        names = path.split("/").drop(1)
        holders = (1...(names.size)).map { |count| names.first(count).join("/") }
        holders.find { |holder| File.file?(File.join(folder, holder)) }
      end
    end
  end
end
