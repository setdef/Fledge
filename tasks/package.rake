# frozen_string_literal: true

# Fledge is installed from its git tags and GitHub Releases, and
# publishing to RubyGems.org is done by a person, never by a rake task
# or an agent. Bundler's gem tasks define release, which
# pushes the branch and a tag to git and the gem to RubyGems.org; this
# removes all three steps and leaves a refusal, and the gemspec's
# allowed_push_host stops a hand-run gem push.
%w[release release:guard_clean release:source_control_push release:rubygem_push].each do |name|
  Rake::Task[name].clear if Rake::Task.task_defined?(name)
end
desc "Refuse: publishing to RubyGems.org is done by hand"
task :release do
  abort "❌ rake release is disabled: a person publishes to RubyGems.org by hand. Releases are git tags and GitHub Releases."
end
