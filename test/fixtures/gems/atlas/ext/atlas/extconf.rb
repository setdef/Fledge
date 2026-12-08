# frozen_string_literal: true

require "mkmf"

pkg_config("gobject-introspection-1.0") or abort "pkg-config finds no gobject-introspection-1.0, whose development files atlas compiles against"
create_makefile("atlas/atlas_native")
