# frozen_string_literal: true

desc "Pin every use of OWNER/REPO to the commit its tag points to, and record it (.config/workflow-pins.yml)"
task "workflow_pins:pin", [:repository, :tag] do |_task, arguments|
  require_relative "workflow_pins"

  repository, tag = arguments.values_at(:repository, :tag)
  abort "❌ usage: rake workflow_pins:pin[OWNER/REPO,TAG]" unless repository && tag

  root = File.expand_path("..", __dir__)
  warn "Asking GitHub for the commit that #{repository}'s tag #{tag} points to"
  commit = WorkflowPins.new(root:).pin(repository, tag, github: -> (name) { GitHubAPI.new(repository: name, token: nil) })
  puts "#{repository}@#{commit} # #{tag}"
end
