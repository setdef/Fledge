# frozen_string_literal: true

require "fiddle"

# Opens the library ext/extconf.rb built by its path, as sassc 2.4.0's
# lib/sassc/native.rb opens libsass with ffi: where RubyGems copies it
# into the gem's lib/, or else where the build left it in ext/.
module Echoer
  dl_ext = RbConfig::MAKEFILE_CONFIG["DLEXT"]
  candidates = [File.expand_path("echoer/libechoer.#{dl_ext}", __dir__), File.expand_path("libechoer.#{dl_ext}", "#{__dir__}/../ext")]

  # The path of the library Fiddle opened.
  PATH = candidates.find { |path| File.exist?(path) } || candidates.first

  library = Fiddle.dlopen(PATH)
  SHOUT = Fiddle::Function.new(library["echoer_shout"], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
  FREE = Fiddle::Function.new(library["echoer_free"], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOID)
  private_constant :SHOUT, :FREE

  # +text+ in capitals, from the library.
  def self.shout(text)
    loud = SHOUT.call(text)
    loud.to_s
  ensure
    FREE.call(loud) if loud
  end
end
