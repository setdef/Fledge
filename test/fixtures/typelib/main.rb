# frozen_string_literal: true

# The typelib probe: an app over atlas, whose extension loads
# GDK-PixBuf's typelib through GObject introspection, by its name, from
# wherever libgirepository finds it, as ruby-gnome's gdk_pixbuf2 does, and
# asks whether it defines Pixbuf. No compiled file names the typelib.

require "atlas"

puts "GdkPixbuf-2.0 defines Pixbuf: #{Atlas.defines?('GdkPixbuf', '2.0', 'Pixbuf')}"
