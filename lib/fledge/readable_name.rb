# frozen_string_literal: true

module Fledge
  module ReadableName # :nodoc:
    # A name is somebody else's text, which can hold a character that a terminal
    # acts on, or that shows as nothing, such as one that turns the text after it
    # around.
    def self.of(name)
      text = name.dup.force_encoding(Encoding::UTF_8)
      return text if text.valid_encoding? && text.match?(/\A[[:print:]&&\P{Cf}]+\z/)

      text.inspect.gsub(/\p{Cf}/) { |character| format('\u%04X', character.ord) }
    end
  end
end
