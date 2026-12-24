# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/cli.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "json"
require "optparse"
require "yaml"

class LicenseAudit
  # The command line:
  #
  #   ruby tasks/license_audit.rb --platform PLATFORM --tree DIR [--opt-in] [--out DIR] [--write] [--expect FILE]
  #   ruby tasks/license_audit.rb --platform PLATFORM --tree DIR [--opt-in] --sources DIR
  #
  # The first audits the tree, prints what it found, writes the SBOM and
  # NOTICES into --out (and with --write into the tree's notices/), and
  # exits 1 on any violation, or, with --expect, on any difference from
  # the violations that file lists. The second writes into DIR the source
  # bundle of the runtime in --tree. With --opt-in, the tree is the
  # platform's opt-in runtime (ADR 111), whose ruby is Outfit's opt-in one.
  class CLI
    def initialize(arguments, out: $stdout, pins: SOURCES)
      @arguments = arguments.dup
      @out = out
      @pins = pins
      @options = {}
    end

    def call
      parse
      return sources if @options[:sources]

      audit
    end

    private def parse
      OptionParser.new do |parser|
        parser.on("--platform NAME") { |value| @options[:platform] = value }
        parser.on("--tree DIR") { |value| @options[:tree] = value }
        parser.on("--opt-in") { @options[:opt_in] = true }
        parser.on("--out DIR") { |value| @options[:out] = value }
        parser.on("--write") { @options[:write] = true }
        parser.on("--expect FILE") { |value| @options[:expect] = value }
        parser.on("--sources DIR") { |value| @options[:sources] = value }
        parser.on("--version VERSION") { |value| @options[:version] = value }
      end.parse!(@arguments)
      raise OptionParser::MissingArgument, "--platform" unless @options[:platform]
    end

    private def version
      @options[:version] || File.read(File.join(ROOT, "lib", "fledge", "version.rb"))[/VERSION = "([^"]+)"/, 1].to_s
    end

    private def sources
      bundle = SourceBundle.new(platform: @options.fetch(:platform), sources: @pins, opt_in: @options.fetch(:opt_in, false))
      path = bundle.write(@options.fetch(:sources), version:, runtime: tree)
      @out.puts(path ? "Wrote #{path}" : "#{@options.fetch(:platform)} publishes no source bundle")
      0
    end

    private def tree
      @options.fetch(:tree) { raise OptionParser::MissingArgument, "--tree" }
    end

    private def audit
      commit = LicenseAudit.commit
      audit = LicenseAudit.new(platform: @options.fetch(:platform), tree:, fledge: commit, opt_in: @options.fetch(:opt_in, false), sources: @pins)
      report = audit.call
      notices = Notices.new(report, commit:, map: audit.map)
      outputs = { "sbom.spdx.json" => "#{JSON.pretty_generate(Spdx.new(report, commit:).to_h)}\n", "NOTICES.txt" => notices.text }
      write(outputs, @options[:out]) if @options[:out]
      write(outputs, File.join(report.tree, "notices")) if @options[:write]
      summarize(report)
      verdict(LicenseAudit.problems(report, notices))
    end

    private def write(outputs, directory)
      FileUtils.mkdir_p(directory)
      outputs.each { |name, content| File.write(File.join(directory, name), content) }
    end

    private def summarize(report)
      present = report.present
      @out.puts "#{report.platform}: #{report.owners.size} files, #{report.binaries.size} compiled, #{present.size} components " \
        "(#{present.count(&:gem_dir)} gems)"
      present.reject(&:gem_dir).each { |component| @out.puts "  #{component.id} #{component.version}: #{component.license}" }
    end

    private def verdict(violations)
      if @options[:expect]
        expected = Array(YAML.safe_load_file(@options[:expect]))
        unexpected = violations.reject { |violation| expected.any? { |line| violation.start_with?(line) } }
        unmet = expected.reject { |line| violations.any? { |violation| violation.start_with?(line) } }
        violations.each { |violation| @out.puts "expected: #{violation}" unless unexpected.include?(violation) }
        unexpected.each { |violation| @out.puts "VIOLATION: #{violation}" }
        unmet.each { |line| @out.puts "EXPECTED BUT NOT FOUND: #{line}" }
        return (unexpected.empty? && unmet.empty?) ? 0 : 1
      end
      violations.each { |violation| @out.puts "VIOLATION: #{violation}" }
      @out.puts(violations.empty? ? "The runtime meets Outfit's licensing rulings." : "#{violations.size} violations.")
      violations.empty? ? 0 : 1
    end
  end
end
