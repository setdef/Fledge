# frozen_string_literal: true

require_relative "mutation/check"
require_relative "mutation/comments"
require_relative "mutation/cli"
require_relative "mutation/record"
require_relative "mutation/report"
require_relative "mutation/run"
require_relative "mutation/scope"
require_relative "mutation/stryker"

exit Mutation::CLI.new(root: File.expand_path("..", __dir__)).call(ARGV) if $PROGRAM_NAME == __FILE__
