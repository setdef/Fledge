# frozen_string_literal: true

# The setup the check before a push starts with (bin/check). It runs
# Bundler frozen, as CI's installs are, so that a Gemfile.lock Bundler
# would write another way fails here. A bundle install that isn't frozen
# rewrites such a file and passes, and the check would then read what was
# rewritten and not what is pushed.
module CheckSetup
  FROZEN = { "BUNDLE_FROZEN" => "true" }.freeze

  # Runs +command+ frozen in the checkout at +root+, and answers whether
  # it passed.
  def self.run(root:, command: %w[mise run setup])
    system(FROZEN, *command, chdir: root)
  end
end
