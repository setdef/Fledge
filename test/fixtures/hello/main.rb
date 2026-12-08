# frozen_string_literal: true

# A program with no Gemfile, run as ruby main.rb: it prints
# "Hello from Ruby VERSION on PLATFORM", PLATFORM being RUBY_PLATFORM,
# and exits with the status its first argument gives, or 0.
#
# The line goes through json first, a C extension of Ruby's standard
# library, so it prints only when the runtime's extensions load.
require "json"

greeting = JSON.parse(JSON.generate({ "version" => RUBY_VERSION, "platform" => RUBY_PLATFORM }))
puts "Hello from Ruby #{greeting.fetch('version')} on #{greeting.fetch('platform')}"
exit Integer(ARGV.fetch(0, "0"))
