# frozen_string_literal: true

require_relative "linux_runtime"

class RuntimeBuilder
  # What a musl Linux runtime's build checks beyond every Linux runtime's
  # (LinuxRuntime): that its programs load only musl's C library, which
  # is also its dynamic loader, as every musl Linux has it.
  class MuslRuntime < LinuxRuntime
    # musl's C library, by its own name and Alpine's, and its dynamic
    # loader.
    SYSTEM = /\A(?:libc\.musl-(?:x86_64|aarch64)\.so\.1|ld-musl-(?:x86_64|aarch64)\.so\.1)\z/
  end
end
