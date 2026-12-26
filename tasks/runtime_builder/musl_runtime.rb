# frozen_string_literal: true

require_relative "../../lib/fledge/oldest_system"
require_relative "linux_runtime"

class RuntimeBuilder
  # What a musl Linux runtime's build checks beyond every Linux runtime's
  # (LinuxRuntime): that its programs load only musl's C library, which
  # is also its dynamic loader, as every musl Linux has it, and that no
  # file of the runtime needs a newer musl than apps on it run on
  # (Fledge::Platform::MUSL_MINIMUM).
  class MuslRuntime < LinuxRuntime
    # musl's C library, by its own name and Alpine's, and its dynamic
    # loader.
    SYSTEM = /\A(?:libc\.musl-(?:x86_64|aarch64)\.so\.1|ld-musl-(?:x86_64|aarch64)\.so\.1)\z/

    # Does what every Linux runtime's build does last (LinuxRuntime#finish),
    # and raises, naming each file and what it takes, when a file of the
    # runtime in +stage+ needs a newer musl.
    def finish(stage)
      super
      oldest = Fledge::OldestSystem.of(@builder.platform, opt_in: @builder.opt_in?)
      problem = oldest.problem(stage, @builder.top) or return
      raise "#{@builder.top} #{problem}"
    end
  end
end
