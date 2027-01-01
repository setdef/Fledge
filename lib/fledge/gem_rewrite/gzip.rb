# frozen_string_literal: true

require "stringio"
require "zlib"

module Fledge
  class GemRewrite
    class Gzip # :nodoc:
      def initialize(bytes)
        @reader = Zlib::GzipReader.new(StringIO.new(bytes))
      end

      def text
        @text ||= @reader.read.to_s.b
      end

      def with(text)
        written = StringIO.new("".b)
        gzip = Zlib::GzipWriter.new(written, Zlib::BEST_COMPRESSION)
        gzip.mtime = @reader.mtime
        gzip.write(text)
        gzip.finish
        written.string
      end
    end
  end
end
