# frozen_string_literal: true

require "glossary"

# Fills in a phrase's %{name} references, %{greeting} with the word
# Glossary gives for it.
module Phrasebook
  VERSION = "1.0.0"

  def self.say(phrase, **values) = format(phrase, greeting: Glossary[:greeting], **values)
end
