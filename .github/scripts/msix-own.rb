# frozen_string_literal: true

# Writes, with Fledge's own writer, the MSIX package of an app folder that
# fledge build wrote, so that check-msix.ps1 can have Windows judge it as it
# judges MakeAppx's:
#
#   ruby -I lib .github/scripts/msix-own.rb PROJECT FOLDER PACKAGE [THUMBPRINT]
#
# With a certificate's thumbprint, the package is signed as --sign signs one.

require "fledge"

project, folder, to, thumbprint = ARGV
app = Fledge::App.at(project)
platform = Fledge::Platform.local
FileUtils.mkdir_p(File.dirname(to))
puts Fledge::Msix.new(identity: app.identity, windows: app.config.windows, folder:, platform:, to:,
  signing: thumbprint && Fledge::Signing.for(platform, thumbprint), writer: Fledge::Msix::Package.new).write
