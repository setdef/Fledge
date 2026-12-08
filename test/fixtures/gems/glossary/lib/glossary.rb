# frozen_string_literal: true

# The words Phrasebook fills its phrases with.
module Glossary
  VERSION = "1.0.0"

  WORDS = { greeting: "hello" }.freeze

  def self.[](word) = WORDS.fetch(word)
end
