# frozen_string_literal: true

require "rbconfig"
require_relative "test_helper"
require_relative "../tasks/decompressor"

# Decompressor.copy, with Ruby standing in for the decompressor, so that
# the test runs where zstd and tar are not.
class DecompressorTest < Minitest::Test
  # A decompressor that writes what it unpacked, 5 MiB of it (more than a
  # pipe holds), and exits with +status+.
  def decompressor(status: 0)
    [RbConfig.ruby, "-e", "$stdout.binmode.write('x' * (5 << 20)); exit #{status}"]
  end

  def test_copies_what_the_decompressor_wrote
    Dir.mktmpdir do |folder|
      path = File.join(folder, "unpacked")

      assert File.open(path, "wb") { |sink| Decompressor.copy(decompressor, to: sink) }
      assert_equal 5 << 20, File.size(path)
    end
  end

  def test_succeeds_when_the_sink_quit_before_the_decompressor_finished
    reader, writer = IO.pipe
    reader.close

    assert Decompressor.copy(decompressor, to: writer)
  ensure
    writer&.close
  end

  def test_fails_when_the_decompressor_fails
    reader, writer = IO.pipe
    reader.close

    refute Decompressor.copy(decompressor(status: 1), to: writer)
  ensure
    writer&.close
  end
end
