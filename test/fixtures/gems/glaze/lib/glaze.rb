# frozen_string_literal: true

require "fiddle"
require "kiln"

# Opens the library ext/glaze/Rakefile linked by its path, where the
# build left it, as ffi-compiler's loader opens a library ffi-compiler
# linked.
module Glaze
  VERSION = "1.0.0"

  # The path of the library Fiddle opened.
  PATH = File.expand_path(
    "../ext/glaze/#{Kiln.folder(RbConfig::CONFIG['host_cpu'], RbConfig::CONFIG['host_os'])}/libglaze_ext.#{RbConfig::CONFIG['DLEXT']}",
    __dir__
  )

  CELSIUS = Fiddle::Function.new(Fiddle.dlopen(PATH)["glaze_celsius"], [Fiddle::TYPE_INT], Fiddle::TYPE_INT)
  private_constant :CELSIUS

  # The degrees Celsius at which a glaze of +cone+ matures, from the
  # library.
  def self.celsius(cone) = CELSIUS.call(cone)
end
