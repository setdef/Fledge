# frozen_string_literal: true

require "json"
require_relative "../mac_signing/gem_files"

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

      # Apple looks inside an archive, and fledge signs no code in one but the
      # .gem file of a gem of the app.
      def advice(folder)
        archives = folder ? errors.filter_map { |path| archive_of(path, folder) }.uniq : [] # : Array[String]
        gems, others = archives.partition { |path| MacSigning::GemFiles.signs?(path) }
        [(about_archives(others) if others.any?), (about_gems(gems) if gems.any?)].compact
      end

      private def about_archives(paths)
        "Apple looks inside an archive that the app holds, and fledge doesn't sign the code there: #{paths.join(', ')}. " \
          "If the app doesn't need it, leave it out of the project. Otherwise unpack it, sign each file of code in it with " \
          "codesign --force --options runtime --timestamp --sign IDENTITY FILE, where IDENTITY is what you give --sign, and pack it again. " \
          "If a gem has it, do that in a copy of the gem, which your Gemfile takes with path:. Then build again."
      end

      private def about_gems(paths)
        "Apple also looks inside the .gem file that the app has of a gem. fledge signs the programs and libraries there, but not an object file, " \
          "or code in an archive inside the gem: #{paths.join(', ')}. Use another version of the gem. Otherwise take out or replace what Apple " \
          "refuses in a copy of the gem, which your Gemfile takes with path:. The app then has no .gem file of it. Then build again."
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
