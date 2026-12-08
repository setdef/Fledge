# frozen_string_literal: true

require "mkmf"

libtally = File.expand_path("../../vendor/libtally", __dir__)
$INCFLAGS << " -I#{libtally.quote}"
create_makefile("tally/tally_native")

# The ffi gem's extconf.rb appends to the Makefile mkmf wrote an include
# of a makefile that builds its libffi and adds it to LOCAL_LIBS
# (ext/ffi_c/extconf.rb and libffi.gnu.mk at 1.17.4), and this does the
# same for libtally.
File.open("Makefile", "a") do |makefile|
  makefile.puts "LIBTALLY_SOURCES = #{libtally}"
  makefile.puts "include $(srcdir)/libtally.mk"
end
