# frozen_string_literal: true

# Calls the library echoer's extconf.rb built, through Ruby's ffi, and
# says which file ffi opened it from.
require "echoer"

library = Echoer.ffi_libraries.first.name
puts "echoer: #{Echoer.shout('hello')} from #{library.split('/').last(3).join('/')}"
