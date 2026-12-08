# frozen_string_literal: true

require "fiddle"

# The two libraries weave carries, opened through Ruby's Fiddle by their
# paths, libweft first, so that the system's loader finds the libweft
# libwarp needs by its own name among what is already loaded. Each opens
# with RTLD_NOW, so that a library whose needs went unmet fails to load.
module Weave
  arch = RUBY_PLATFORM.split("-").first
  suffix = RUBY_PLATFORM.include?("darwin") ? "dylib" : "so"
  weft = Fiddle::Handle.new(File.join(__dir__, "libweft.#{arch}.#{suffix}"), Fiddle::Handle::RTLD_NOW)
  warp = Fiddle::Handle.new(File.join(__dir__, "libwarp.#{arch}.#{suffix}"), Fiddle::Handle::RTLD_NOW)

  TWICE = Fiddle::Function.new(weft["weft_twice"], [Fiddle::TYPE_INT], Fiddle::TYPE_INT)
  KNOT = Fiddle::Function.new(warp["warp_knot"], [Fiddle::TYPE_INT], Fiddle::TYPE_INT)
end
