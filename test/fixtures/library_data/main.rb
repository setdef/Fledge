# frozen_string_literal: true

# Prints two data files that lexicon's library reads: one it finds by its
# own path, and one it finds by the variable the gem's Ruby sets.
require "lexicon"

puts "beside the library: #{Lexicon.beside_library('greeting.txt')}"
puts "by LEXICON_LIBRARY: #{Lexicon.by_environment('fox.txt')}"
