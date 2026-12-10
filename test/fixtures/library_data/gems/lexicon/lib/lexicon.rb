# frozen_string_literal: true

require "fiddle"

# A native library that reads data files in the two ways a toolkit's
# library does: from a folder it finds from the path of its own file, as
# Tcl finds its script library beside libtcl, and from a folder an
# environment variable names, as Tcl does with TCL_LIBRARY, which the
# gem for Tk sets before it starts Tcl. This file sets LEXICON_LIBRARY
# the same way, before the library asks.
module Lexicon
  FOLDER = File.join(__dir__, "lexicon")
  SUFFIX = if RUBY_PLATFORM.include?("darwin")
    "dylib"
  elsif RUBY_PLATFORM.match?(/mingw|mswin/)
    "dll"
  else
    "so"
  end
  ENV["LEXICON_LIBRARY"] = File.join(FOLDER, "words")

  LIBRARY = Fiddle::Handle.new(File.join(FOLDER, "liblexicon.#{RUBY_PLATFORM.split('-').first}.#{SUFFIX}"), Fiddle::Handle::RTLD_NOW)
  private_constant :LIBRARY

  # The file +name+ of the folder beside the library, without its final newline.
  def self.beside_library(name) = read("lexicon_beside_library", name)

  # The file +name+ of the folder LEXICON_LIBRARY names, without its final newline.
  def self.by_environment(name) = read("lexicon_by_environment", name)

  def self.read(function, name)
    reader = Fiddle::Function.new(LIBRARY[function], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
    buffer = Fiddle::Pointer.malloc(4096, Fiddle::RUBY_FREE)
    length = reader.call(name, buffer, 4096)
    raise IOError, "#{function} could not read #{name}" if length.negative?

    buffer.to_str(length).force_encoding(Encoding::UTF_8).chomp
  end
  private_class_method :read
end
