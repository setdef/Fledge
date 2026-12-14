# frozen_string_literal: true

# With a PLATFORM and optin after it, the check of apps built on that
# platform's opt-in runtime (ADR 111), against the Ruby that runtime came from.
desc "Compare a built app's Ruby with ruby main.rb on the runtime's own Ruby (on PLATFORM's opt-in runtime with optin)"
task :parity, [:platform, :opt_in] do |_task, arguments|
  ruby "tasks/parity.rb", *arguments.to_a
end
