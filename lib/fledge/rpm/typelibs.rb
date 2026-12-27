# frozen_string_literal: true

module Fledge
  module Rpm
    # Which package of Fedora's and Red Hat Enterprise Linux's has a typelib.
    #
    # Their packages say nothing of the typelibs in them that dnf can look
    # up, as they do of their libraries. A package could ask for the typelib
    # by its path, but dnf on Fedora 45 and Enterprise Linux 10 reads the
    # lists of files only when a person asks it to, and otherwise refuses the
    # package. So these are the packages of the typelibs that the ruby-gnome
    # gems load, which have one name on every release that has them (Fedora 44
    # and 45, AlmaLinux 8 to 10, read on December 27, 2026).
    module Typelibs # :nodoc:
      # GLib's typelibs moved to glib2, which gobject-introspection needs
      # where it no longer has them.
      PACKAGES = {
        "atk" => %w[Atk-1.0],
        "gdk-pixbuf2" => %w[GdkPixbuf-2.0],
        "gobject-introspection" => %w[GIRepository-2.0 GLib-2.0 GModule-2.0 GObject-2.0 Gio-2.0 cairo-1.0],
        "graphene" => %w[Graphene-1.0],
        "gstreamer1" => %w[Gst-1.0 GstBase-1.0],
        "gstreamer1-plugins-base" => %w[GstApp-1.0 GstAudio-1.0 GstPbutils-1.0 GstVideo-1.0],
        "gtk3" => %w[Gdk-3.0 Gtk-3.0],
        "gtk4" => %w[Gdk-4.0 Gsk-4.0 Gtk-4.0],
        "gtksourceview3" => %w[GtkSource-3.0],
        "harfbuzz" => %w[HarfBuzz-0.0],
        "libnotify" => %w[Notify-0.7],
        "librsvg2" => %w[Rsvg-2.0],
        "libsoup" => %w[Soup-2.4],
        "libsoup3" => %w[Soup-3.0],
        "pango" => %w[Pango-1.0 PangoCairo-1.0 PangoFT2-1.0],
        "poppler-glib" => %w[Poppler-0.18],
        "vte291" => %w[Vte-2.91],
        "vte291-gtk4" => %w[Vte-3.91],
        "webkit2gtk4.1" => %w[WebKit2-4.1],
        "webkitgtk6.0" => %w[WebKit-6.0],
      }.freeze

      # The package that has +typelib+, a namespace and its version, or
      # +nil+ when it isn't one of these.
      def self.package(typelib)
        PACKAGES.find { |_, typelibs| typelibs.include?(typelib) }&.first
      end
    end
  end
end
