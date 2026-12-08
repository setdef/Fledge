# frozen_string_literal: true

require "atlas/atlas_native"

# Typelibs, found by their names through GObject introspection's
# libgirepository.
module Atlas
  VERSION = "1.0.0"

  # Whether the typelib of +namespace+ at +version+ defines +name+. Raises
  # Atlas::TypelibNotFound when libgirepository finds no such typelib.
  def self.defines?(namespace, version, name)
    native_defines(namespace, version, name)
  end
end
