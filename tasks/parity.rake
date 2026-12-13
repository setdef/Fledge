# frozen_string_literal: true

# With a PLATFORM and copyleft after it, the check of apps built on that
# platform's copyleft runtime (ADR 111), against the Ruby that runtime came from.
desc "Compare a built app's Ruby with ruby main.rb on the runtime's own Ruby (on PLATFORM's copyleft runtime with copyleft)"
task :parity, [:platform, :copyleft] do |_task, arguments|
  ruby "tasks/parity.rb", *arguments.to_a
end
