# frozen_string_literal: true

require "open3"

# Runs a decompressor (zstd, 7-Zip) whose output goes to a program that
# may quit before the decompressor has written all of it, as tar does.
module Decompressor
  # Whether the decompressor +command+ succeeded, having written what it
  # unpacked to +sink+. tar quits reading at the archive's end marker,
  # before the decompressor has written the padding after it, so a
  # decompressor wired straight to tar is sometimes killed by the closed
  # pipe, and a good archive reported bad. This reads the decompressor to
  # its end whether or not +sink+ still listens.
  def self.copy(command, to:)
    Open3.popen2(*command) do |input, unpacked, decompressor|
      input.close
      unpacked.binmode
      begin
        IO.copy_stream(unpacked, to)
      rescue Errno::EPIPE, Errno::EINVAL # a closed pipe, which Windows may report as either
        IO.copy_stream(unpacked, File::NULL)
      end
      decompressor.value.success?
    end
  end
end
