# frozen_string_literal: true

module Fledge
  module FilePieces # :nodoc:
    PIECE = 64 * 1024 * 1024

    def self.read(path)
      File.open(path, "rb") { |file| read_from(file) }
    end

    def self.write(path, content)
      File.open(path, "wb") { |file| write_to(file, content) }
    end

    def self.read_from(file, piece: PIECE)
      content = String.new(capacity: file.size)
      part = String.new
      content << part while file.read(piece, part)
      content
    end

    def self.write_to(file, content, piece: PIECE)
      0.step(content.bytesize - 1, piece) { |start| file.write(content.byteslice(start, piece)) }
    end
  end
end
