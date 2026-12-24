# frozen_string_literal: true

require_relative "pinned"

class LicenseAudit
  class SourceFolder
    # NSIS's source, and what of its release a Windows runtime holds.
    class Nsis < Pinned
      private def instructions
        source = pin.fetch("source")
        binary = pin.fetch("binary")
        <<~BUILD
          tools/nsis/ in Fledge's #{platform} runtime holds files of NSIS
          #{pin.fetch('version')}'s release for Windows, #{File.basename(binary.fetch('url'))} (SHA-256
          #{binary.fetch('sha256')}, from #{binary.fetch('url')}),
          unchanged: makensis, which fledge build runs to compile an app's setup
          program, and the stub, plug-ins, and Modern UI it compiles one from.
          NSIS built that release from #{here(File.basename(source.fetch('url')))}, which is in
          this folder (SHA-256 #{source.fetch('sha256')}, from
          #{source.fetch('url')}).

          A setup program built on an opt-in runtime begins with NSIS's stub for
          solid LZMA compression, and makensis holds LZMA's compressor. NSIS's
          LZMA module is under the Common Public License, version 1.0, and this
          folder holds its source.
        BUILD
      end
    end
  end
end
