# frozen_string_literal: true

require_relative "pinned"

class LicenseAudit
  class SourceFolder
    # The source of the libfuse linked into AppImage's runtime.
    class Libfuse < Pinned
      private def instructions
        <<~BUILD
          libfuse #{pin.fetch('version')}, #{here(File.basename(pin.fetch('url')))} in this folder (SHA-256
          #{pin.fetch('sha256')}, from #{pin.fetch('url')}), is the
          libfuse that AppImage's type 2 runtime links statically into
          tools/appimage-runtime, unchanged, built with meson as a static
          library; ../appimage-runtime/BUILD.txt says how, and how to rebuild
          the runtime with it, or with another libfuse.
        BUILD
      end
    end
  end
end
