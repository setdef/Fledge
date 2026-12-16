# frozen_string_literal: true

require_relative "musl_runtime"
require_relative "outfit_linux"

class RuntimeBuilder
  # musl Linux on Outfit's musl ruby, built in Alpine
  # (.github/scripts/linux-runtime.sh) as glibc Linux's runtime is in
  # manylinux (OutfitLinux), with musl's hardening and checks (MuslRuntime).
  class OutfitMusl < OutfitLinux
    def hardening_kind
      :musl
    end

    private def linux_runtime
      MuslRuntime.new(@builder)
    end
  end
end
