# frozen_string_literal: true

# Calls the library echoer's extconf.rb built, through Fiddle, and says
# which file Fiddle opened it from.
require "echoer"

puts "echoer: #{Echoer.shout('hello')} from #{Echoer::PATH.split('/').last(3).join('/')}"
