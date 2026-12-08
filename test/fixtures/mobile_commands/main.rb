# frozen_string_literal: true

# An Android app runs the command of a gem its Gemfile
# locks, chores, which no runtime has, by its name, as a
# program under bundle exec runs it: by name, from a
# shell, and with ruby -S, each a child Ruby with the
# app's bundle. tasks/mobile_parity.rb builds it with
# fledge android project, runs it on the emulator, and
# checks the line; iOS lets no app run a program.
require "rbconfig"

version = ["--execute", "print Chores::VERSION"]
by_name = IO.popen(["chores", *version], &:read)
from_a_shell = `chores --execute 'print Chores::VERSION' 2>&1`
with_ruby_s = IO.popen([RbConfig.ruby, "-S", "chores", *version], &:read)
puts "MobileCommands runs chores by name (#{by_name}), from a shell (#{from_a_shell}), and with ruby -S (#{with_ruby_s}), " \
  "with Bundler's chores #{Gem.loaded_specs.fetch('chores').version}, on #{RUBY_PLATFORM}"
