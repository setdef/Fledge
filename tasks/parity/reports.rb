# frozen_string_literal: true

require "json"
require_relative "../../lib/fledge/mac_bundle"

class Parity
  # What the probe reports, read, made comparable across two runs, and
  # compared: every fact that differs, and whether JUSTIFIED explains
  # each difference.
  module Reports
    # What the probe (test/fixtures/parity/main.rb) reports for a child
    # that Windows ended with STATUS_CONTROL_C_EXIT, as it ends some
    # console programs a windowed program starts, rubyw.exe's too.
    LOST_CHILD = "<lost to STATUS_CONTROL_C_EXIT>"

    # The JSON report in a probe's standard output.
    def self.report(output)
      line = output.lines.reverse.find { |candidate| candidate.start_with?("FLEDGE-PARITY ") }
      raise "the probe printed no report:\n#{output}" unless line

      JSON.parse(line.delete_prefix("FLEDGE-PARITY "))
    end

    # +report+ with every path it names relative to a placeholder: <app>
    # (the probe's own folder), <project> (its project's root, when that is
    # another), <prefix>, <home>, <user-gems> (RubyGems' Gem.user_dir, the
    # person's own gems wherever XDG_DATA_HOME puts them), and <work>
    # (+work+), with backslashes as slashes. In a Mac bundle, a path through
    # one of the links in Contents/MacOS is the same path in the prefix.
    def self.normalize(report, work:)
      paths = report.fetch("paths")
      tokens = { paths.fetch("project", paths.fetch("app")) => "<project>" }
      tokens[paths.fetch("app")] = "<app>"
      tokens[paths.fetch("user_dir")] = "<user-gems>" if paths.key?("user_dir")
      tokens.merge!(paths.fetch("prefix") => "<prefix>", paths.fetch("home") => "<home>", work => "<work>")
      tokens.merge!(bundle_links(paths.fetch("prefix")))
      replacements = tokens.flat_map { |path, token| variants(path).map { |variant| [variant, token] } }.sort_by { |path, _| -path.size }
      rewrite(report.except("paths"), replacements)
    end

    # The links a Mac bundle whose prefix is +prefix+ holds in
    # Contents/MacOS, each with the path in the prefix it stands for.
    def self.bundle_links(prefix)
      return {} unless prefix.end_with?("/Contents/Resources")

      macos = File.join(File.dirname(prefix), "MacOS")
      Fledge::MacBundle::LINKED.to_h { |name| [File.join(macos, name), "<prefix>/#{name}"] }
    end

    def self.variants(path)
      [path, path.tr("\\", "/"), File.realpath(path).tr("\\", "/")].uniq
    rescue SystemCallError
      [path, path.tr("\\", "/")].uniq
    end

    def self.rewrite(value, replacements)
      case value
      when String then replacements.reduce(value.tr("\\", "/")) { |text, (path, token)| text.gsub(path.tr("\\", "/"), token) }
      when Array then value.map { |element| rewrite(element, replacements) }
      when Hash then value.to_h { |key, element| [rewrite(key, replacements), rewrite(element, replacements)] }
      else value
      end
    end

    # A fact as a list of strings to compare: each element of an Array, in
    # order, each KEY=VALUE of a Hash, sorted, or the one value of anything
    # else. A Hash's order is how the environment happened to be built (the
    # launcher puts the person's variables back after Ruby boots, and
    # Bundler adds its own), not something Ruby promises an app.
    def self.elements(value)
      case value
      when Array then value.map { |element| JSON.generate(element) }
      when Hash then value.map { |key, element| "#{JSON.generate(key)}=#{JSON.generate(element)}" }.sort
      else [JSON.generate(value)]
      end
    end

    # The facts that differ between two normalized reports, for the script
    # check or, with +check+ :bundle, the gem-shaped one. A difference is
    # justified when every element found on one side only is explained by
    # some justification for that fact, and the elements both sides share
    # come in the same order, and each justification that pairs elements
    # (Justification#paired?) pairs those it explains.
    def self.compare(reference, app, platform:, check: :script)
      reference, app = without_lost_children(reference, app) if check == :windowed
      (reference.keys | app.keys).filter_map do |fact|
        expected = elements(reference[fact])
        actual = elements(app[fact])
        next if expected == actual

        only_in_reference = expected - actual
        only_in_app = actual - expected
        applicable = JUSTIFIED.select { |candidate| candidate.applies?(fact, platform, check) }
        explained = only_in_reference.map { |element| [element, :reference, applicable.find { |candidate| candidate.explains?(element, :reference) }] } +
          only_in_app.map { |element| [element, :app, applicable.find { |candidate| candidate.explains?(element, :app) }] }
        used = explained.map(&:last)
        justified = !used.empty? && used.none?(&:nil?) && (expected - only_in_reference) == (actual - only_in_app) && paired?(explained)
        Difference.new(fact:, only_in_reference:, only_in_app:, justifications: justified ? used.compact.uniq : [])
      end
    end

    # +reference+ and +app+, two reports or parts of them, with LOST_CHILD
    # on both sides wherever either has it, since losing a child is Ruby's
    # behavior on Windows, and a lost child leaves nothing to compare. What
    # only one side reports stays as it is.
    def self.without_lost_children(reference, app)
      return [LOST_CHILD, LOST_CHILD] if [reference, app].include?(LOST_CHILD)
      return [reference, app] unless reference.is_a?(Hash) && app.is_a?(Hash)

      (reference.keys & app.keys).each_with_object([reference.dup, app.dup]) do |key, (expected, actual)|
        expected[key], actual[key] = without_lost_children(reference[key], app[key])
      end
    end

    # Whether each justification in +explained+ (element, side, and
    # justification, for each element found on one side only) that pairs
    # elements captures the same from the reference's as from the app's.
    def self.paired?(explained)
      explained.group_by(&:last).all? do |justification, entries|
        next true unless justification&.paired?

        sides = entries.group_by { |_, side, _| side }
        captured = %i[reference app].map do |side|
          sides.fetch(side, []).map { |element, _, _| justification.captures(element, side).to_a }.sort
        end
        captured.first == captured.last
      end
    end
  end
end
