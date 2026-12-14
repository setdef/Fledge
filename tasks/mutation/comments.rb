# frozen_string_literal: true

module Mutation
  # The comments in Ruby that turn a change off (Stryker (for Ruby)'s
  # disable comments, docs/configuration.md there, "Disable comments"). A
  # change that no test can tell from the code is written beside it, with
  # its reason after a colon; without one the report calls the change
  # ignored by a comment, and Check refuses it. Reading the files finds
  # that before a run does.
  module Comments
    # A comment that turns changes off, and the reason it gives, if any.
    DISABLE = /#\s?Stryker\s+disable(?:\s+next-line)?\s+[^:\n]*(?::[ \t]*(?<reason>\S[^\n]*)?)?\s*$/

    # The numbers of the lines of +source+ whose disable comment gives no
    # reason.
    def self.without_reason(source)
      source.lines.each_with_index.filter_map do |line, index|
        found = line.match(DISABLE)
        index + 1 if found && found[:reason].nil?
      end
    end
  end
end
