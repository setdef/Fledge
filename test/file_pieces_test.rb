# frozen_string_literal: true

require_relative "test_helper"
require "stringio"

# Fledge::FilePieces: a whole file, read and written a piece at a time, with
# pieces of a few bytes in place of a file of more than 2 GiB.
class FilePiecesTest < Minitest::Test
  # A file in memory that refuses what macOS refuses, a call for more than
  # +most+ bytes.
  class Limited < StringIO
    def initialize(content, most:)
      super(content)
      @most = most
    end

    def read(size, *)
      raise Errno::EINVAL if size > @most

      super
    end

    def write(content)
      raise Errno::EINVAL if content.bytesize > @most

      super
    end
  end

  CONTENTS = ["", "abc", "abcd", "abcde", "é\r\n\xFF\x00" * 3].map(&:b).freeze

  def test_no_call_asks_for_more_than_a_piece
    CONTENTS.each do |content|
      file = Limited.new(+"".b, most: 4)
      Fledge::FilePieces.write_to(file, content, piece: 4)

      assert_equal content, file.string
      assert_equal content, Fledge::FilePieces.read_from(Limited.new(content, most: 4), piece: 4)
    end
    assert_operator Fledge::FilePieces::PIECE, :<, 2 ** 31
  end

  def test_a_file_on_disk_keeps_its_bytes
    Dir.mktmpdir do |dir|
      path = File.join(dir, "file")
      [*CONTENTS, "é\n"].each do |content|
        Fledge::FilePieces.write(path, content)

        assert_equal content.b, File.binread(path)
        assert_equal content.b, Fledge::FilePieces.read(path)
        assert_equal Encoding::BINARY, Fledge::FilePieces.read(path).encoding
      end
    end
  end
end
