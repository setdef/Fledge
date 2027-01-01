# frozen_string_literal: true

require_relative "toolchain"

module Fledge
  class NativeBuild
    # What a computer with macOS or Linux, +platform+, compiles gems with: the
    # compiler and +make+ on its PATH. Msys2Toolchain answers the same on
    # Windows.
    class SystemToolchain < Data.define(:platform) # :nodoc:
      # No MSYS2, which only Windows has.
      def msys2
        nil
      end

      # Does nothing: whether these tools are there shows once a gem fails.
      def check(_packages)
        nil
      end

      # What to say after a gem failed to compile (Toolchain.advice).
      def advice(missing, _metadata)
        Toolchain.advice(missing, platform)
      end
    end
  end
end
