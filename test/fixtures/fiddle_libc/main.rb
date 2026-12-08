# frozen_string_literal: true

# Calls the C library's strlen by name through Fiddle, so the runtime's
# fiddle extension, with the libffi compiled into it, must load and call
# out, and prints the same line under bundle exec and in the built app.
# Pass a number to exit with it, as examples/hello does.
require "fiddle"

strlen = Fiddle::Function.new(Fiddle::Handle::DEFAULT["strlen"], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_SIZE_T)
puts "fiddle #{Fiddle::VERSION}: strlen(\"hello\") is #{strlen.call('hello')}"
exit Integer(ARGV.fetch(0, "0"))
