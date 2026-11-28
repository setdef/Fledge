# frozen_string_literal: true

desc "Compare a built app's Ruby with ruby main.rb on the runtime's own Ruby"
task :parity do
  ruby "tasks/parity.rb"
end
