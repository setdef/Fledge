# frozen_string_literal: true

# What the plan job's summary says of the commits that could have broken
# each check (Suspects), in Markdown: for whoever looks at a red run, and
# knows which check failed, the commits to look at.
#
# It is written for every run, before any check has run, since a job after
# the checks that wrote it for red runs alone would hold a runner of its
# own, and would wait for the slowest leg.
class Suspects
  class Report
    TITLE = "### The commits that could have broken each check"

    # +suspects+ is a Suspects, +checks+ the names of the checks the run
    # does, and +base+ the commit of trunk's newest green run, with which
    # the run's checks that leave no record of a pass are compared.
    def initialize(suspects, checks:, base:)
      @suspects = suspects
      @checks = checks
      @base = base
    end

    def to_s
      [
        TITLE,
        "Those since the check last passed that touch a file it reads.",
        *@checks.group_by { |check| @suspects.of(check) }.map { |commits, checks| section(checks.map { |check| "`#{check}`" }.join(", "), commits) },
        section("The lint gate, the Fledge app, the apps, and ruby/spec, which leave no record of a pass: every commit since the last green run", @suspects.since(@base)),
      ].join("\n\n")
    end

    private def section(heading, commits)
      return "**#{heading}:** none. The runtime the check was given, or the runner, can still be at fault." if commits.empty?

      ["**#{heading}**", "", *commits.map { |commit| "- `#{commit.sha}` #{plain(commit.subject)}" }].join("\n")
    end

    # A commit's subject is text that anyone may have written, so none of it
    # is read as Markdown or HTML.
    private def plain(subject) = subject.gsub(/[\\`*_\[\]|~&<>]/) { |mark| "\\#{mark}" }
  end
end
