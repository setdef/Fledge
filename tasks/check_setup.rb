# frozen_string_literal: true

require "open3"
require "timeout"
require_relative "check_time"
require_relative "process_tree"

# The setup the check before a push starts with (bin/check). It runs
# Bundler frozen, as CI's installs are, so that a Gemfile.lock Bundler
# would write another way fails here. A bundle install that isn't frozen
# rewrites such a file and passes, and the check would then read what was
# rewritten and not what is pushed.
#
# A setup with nothing to install is part of the check's time (CheckTime),
# and is ended when that runs out. One that has a tool or a gem to install
# says so, and runs to its end.
module CheckSetup
  FROZEN = { "BUNDLE_FROZEN" => "true" }.freeze
  # Lists each tool mise.toml pins that is missing, and nothing else.
  TOOLS = %w[mise ls --current --missing].freeze
  # Passes when every gem Gemfile.lock locks is installed.
  GEMS = %w[mise x -- bundle check].freeze

  # Runs +command+ frozen in the checkout at +root+, and answers whether
  # it passed, or nil when +time+ (a CheckTime) ran out first. +installs+
  # says whether there is something to install, which +out+ is then told.
  def self.run(root:, time:, command: %w[mise run setup], installs: -> { installs?(root:) }, out: $stdout)
    installing = within(time.left) { installs.call }
    return if installing.nil?

    if installing
      out.puts "Setup has tools or gems to install: the check's #{CheckTime::LIMIT} seconds start once it has."
      out.flush
    end
    passed = within(installing ? nil : time.left) { ProcessTree.run(FROZEN, *command, chdir: root) }
    time.restart if installing
    passed
  end

  # Whether a tool or a gem that the checkout at +root+ pins is missing:
  # +tools+ lists missing tools, and +gems+ passes when no gem is.
  def self.installs?(root:, tools: TOOLS, gems: GEMS)
    missing, _err, _status = Open3.capture3(*tools, chdir: root)
    !missing.strip.empty? || !system(*gems, chdir: root, out: File::NULL, err: File::NULL)
  end

  # What the block answers, or nil when it takes more than +seconds+
  # (none: as long as it takes).
  private_class_method def self.within(seconds)
    return yield unless seconds
    return if seconds <= 0

    Timeout.timeout(seconds) { yield }
  rescue Timeout::Error
    nil
  end
end
