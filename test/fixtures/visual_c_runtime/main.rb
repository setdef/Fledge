# frozen_string_literal: true

# Calls Microsoft's C++ runtime through msvc_clock's extension, then
# prints the file Windows loaded each DLL of the runtime from: the app's
# copies, when the app holds them.

require "msvc_clock"

puts "frequency: #{MsvcClock.frequency}"
%w[msvcp140.dll vcruntime140.dll vcruntime140_1.dll].each do |dll|
  puts "#{dll}: #{MsvcClock.loaded_from(dll)}"
end
