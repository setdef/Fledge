# frozen_string_literal: true

desc "Run ruby/spec on stock Ruby and in a built app, and compare (tasks/ruby_spec.rb)"
task :ruby_spec do
  ruby "tasks/ruby_spec.rb"
end
