# frozen_string_literal: true

# The weave probe: an app over weave, whose libwarp needs libweft by a name
# no file of the gem has (libweft.so.1 on Linux, @rpath/libweft.1.dylib on
# macOS), the SONAME or install name of the libweft the gem carries under
# another file name. They load because weave loads libweft first, by its
# path, and the system's loader then finds it by that name among what is
# already loaded. It calls a function of each.

require "weave"

puts "weft: twice 3 is #{Weave::TWICE.call(3)}"
puts "warp: knot 3 is #{Weave::KNOT.call(3)}"
