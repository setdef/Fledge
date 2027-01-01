# frozen_string_literal: true

module Fledge
  class Nsis
    class Capacity # :nodoc:
      # NSIS places what a setup program holds with signed 32-bit numbers, so
      # 2,147,483,647 bytes is the most. The files aren't all of it. The
      # script, which grows with the number of files, and the uninstaller
      # share the space, and files that don't compress come out larger, by up to
      # 1.4% with LZMA. Past that, makensis fails, or succeeds and writes a
      # setup program that doesn't install the app.
      MOST = 2_100_000_000

      def initialize(most: MOST)
        @most = most
      end

      def to_s
        digits(@most)
      end

      def excess(contents)
        largest = contents.files.max_by { |path| contents.size_of(path) }
        return if largest.nil? || contents.size <= @most
        return "#{largest} alone has #{digits(contents.size_of(largest))}" if contents.size_of(largest) > @most

        # makensis keeps one copy of files with the same contents.
        size = contents.distinct_size
        "the app's files have #{digits(size)} together" if size > @most
      end

      private def digits(number)
        number.to_s.gsub(/(?<=\d)(?=(\d{3})+\z)/, ",")
      end
    end
  end
end
