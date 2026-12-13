# frozen_string_literal: true

class RubySpec
  # What mspec-run reports, read: each failure and error, the totals,
  # and what is wrong with a run.
  module Results
    # One run of mspec-run over +directory+ (core, library, ...):
    # +failures+, each failed or errored example's directory and
    # description mapped to what MSpec printed about it, +totals+,
    # MSpec's last line ("N files, N examples, ..."), or nil when the run
    # stopped before it printed one, +reported+, how many failures and
    # errors it read, which is more than +failures+ holds when two share a
    # name, and +output+, the last lines it printed.
    class Run < Data.define(:directory, :failures, :totals, :reported, :output)
      def initialize(directory:, failures:, totals:, reported: nil, output: "")
        super
      end

      # How many spec files the totals count, or nil.
      def files
        totals.to_s[/\A(\d+) files?,/, 1]&.to_i
      end

      # What is wrong with this run, as a line for a person each, given
      # +held+, how many spec files its directory holds, and +excused+, the
      # names of the failures that are no problem (RubySpec::JUSTIFIED, for
      # a phone). The run passes when it has none: it finished, it has no
      # other failure and no error, and MSpec loaded every spec file the
      # directory holds, as a run that skipped a file or a folder would not
      # have.
      def problems(held, excused: [])
        return ["#{directory}: the run did not finish, and printed last:\n#{output.lines.map { |line| "    #{line.chomp}" }.join("\n")}"] if totals.nil?

        found = failures.except(*excused).map { |name, detail| "#{name} failed:\n#{detail.lines.first(6).map { |line| "    #{line.chomp}" }.join("\n")}" }
        found << "#{directory}: the totals count #{counted.inspect} failures and errors, but #{reported} are named" unless counted == reported
        found << "#{directory}: ran #{files.inspect} of the #{held} spec files it holds" unless files == held
        found
      end

      # How many failures and errors the totals count, or nil.
      def counted
        totals&.scan(/(\d+) (?:failure|error)s?,/)&.flatten&.sum(&:to_i)
      end
    end

    # The Run that mspec-run's +output+ for +directory+ reports. MSpec's
    # default formatter numbers each failure ("1)"), then prints its
    # description ending in FAILED or ERROR, after "An exception occurred
    # during: HOOK" for an error in a hook, then the message and
    # backtrace, until the next number or "Finished in". A run of several
    # directories in one process, as on a phone, names each failure's
    # directory itself (RubySpecPhoneFormatter), and is read with
    # +directory+ nil.
    #
    # An error outside any example has no description of an example, so
    # MSpec prints its one line, "An exception occurred during: WHERE
    # ERROR" (ExceptionState#initialize, mspec/runner/exception.rb, lines
    # 11 to 19 at MSpec 521207f, with no state): WHERE is "loading PATH"
    # for a spec file that fails to load, a hook ("before :all", "after
    # :all") for an error in one that runs before or after a describe's
    # examples, or the describe's own name for an error in its body. A
    # file that fails to load is named by PATH inside ruby/spec, since
    # stock Ruby and the app load ruby/spec from different folders; the
    # rest by the spec file being loaded when it happened, the backtrace's
    # frame of "<top (required)>", and the line of that file the error
    # came through (Results.outside).
    def self.read(directory, output)
      lines = output.b.gsub("\r\n", "\n").lines
      failures = {}
      reported = 0
      lines.each_with_index do |line, index|
        next unless line.match?(/\A\d+\)\n\z/)

        at = index + 1
        first = lines[at].to_s.chomp
        during = first[/\AAn exception occurred during: (.+) (?:FAILED|ERROR)\z/, 1]
        at += 1 if during.nil? && first.start_with?("An exception occurred during:")
        detail = lines.drop(at + 1).take_while { |rest| !rest.match?(/\A(?:\d+\)|Finished in )/) }.join
        description = during ? outside(directory, during, detail) : lines[at].to_s.chomp[/\A(.*) (?:FAILED|ERROR)\z/, 1]
        next unless description

        reported += 1
        failures[[directory, description.dup.force_encoding(Encoding::UTF_8).scrub].compact.join(": ")] = detail
      end
      totals = lines.grep(/\A\d+ files?, \d+ examples?, /).last&.chomp
      Run.new(directory:, failures:, totals:, reported:, output: lines.last(6).join)
    end

    # The name of an error outside any example, in +during+ (WHERE, as
    # Results.read describes it) with +detail+ its message and backtrace:
    # "loading PATH", or "An exception occurred during: WHERE, at
    # FILE:LINE", with FILE the spec file being loaded and LINE the line
    # of it nearest the error, or without them when the backtrace names
    # no spec file. Each PATH and FILE is from where ruby/spec's
    # +directory+ begins; with +directory+ nil, the directory is FILE's
    # own, named before it as a run of one directory names it.
    def self.outside(directory, during, detail)
      if (path = during[/\Aloading (.+)\z/, 1])
        inside = inside(directory, path) or return "loading #{path}"
        return directory ? "loading #{inside}" : "#{inside.split('/').first}: loading #{inside}"
      end

      frames = detail.lines.filter_map { |frame| frame.chomp.match(/\A(.+?):(\d+):in /) }
      file = frames.reverse_each.find { |frame| frame.post_match.include?("<top (required)>") && inside(directory, frame[1]) }
      return "An exception occurred during: #{during}" unless file

      line = frames.find { |frame| frame[1] == file[1] }[2]
      inside = inside(directory, file[1])
      named = "An exception occurred during: #{during}, at #{inside}:#{line}"
      directory ? named : "#{inside.split('/').first}: #{named}"
    end

    # +path+ from where ruby/spec's +directory+, or any of DIRECTORIES
    # when nil, begins, or nil when it is not inside one.
    def self.inside(directory, path)
      path[%r{/spec/((?:#{directory ? Regexp.escape(directory) : DIRECTORIES.join('|')})/.+)\z}, 1]
    end
  end

  # Examples that may fail in a phone's app, on +platforms+, and why that
  # is right: each of +examples+ is an example's directory and
  # description, or a Regexp for a family of them, and each must be among
  # the failures of every run on its platforms (Justification.unused), so
  # none outlives the failure it was written for or explains more than the
  # runs show.
  class Justification < Data.define(:examples, :platforms, :reason)
    def explains?(name, platform)
      platforms.include?(platform) && examples.any? { |example| Justification.names?(example, name) }
    end

    # Whether +example+, a name or a Regexp, names +name+.
    def self.names?(example, name)
      example.is_a?(Regexp) ? example.match?(name) : example == name
    end

    # The examples of each of +justifications+ on +platform+ that none of
    # the +failures+ (names) is.
    def self.unused(justifications, failures, platform)
      justifications.select { |justification| justification.platforms.include?(platform) }.flat_map do |justification|
        justification.examples.reject { |example| failures.any? { |name| names?(example, name) } }
      end.map { |example| example.is_a?(Regexp) ? example.inspect : example }
    end
  end
end
