# frozen_string_literal: true

require_relative "archive"
require_relative "error"
require_relative "runtimes"

module Fledge
  # NSIS's compiler, which makes a Windows app's setup program, for a Mac or
  # a Linux computer that builds one. NSIS releases it for Windows alone,
  # and the Windows runtime holds that one, with the stubs, plug-ins, and
  # headers that either reads. So each release of Fledge publishes builds of
  # it for the other computers, which only a build that writes a setup
  # program fetches. Nothing of it goes into an app.
  module Makensis # :nodoc:
    # The program's name in its archive.
    PROGRAM = "makensis"

    # What a person is told of the download. The task that builds the
    # archive holds it to MOST bytes.
    NOTE = "NSIS's compiler (less than 2 MB), which writes a Windows app's setup program"
    MOST = 2_000_000

    # How to have it where its download or its folder doesn't give it.
    GUIDE = "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/runtimes.md#makensis-for-a-windows-app"

    # The path of the makensis that runs on +computer+, a Fledge::Platform,
    # fetched through +runtimes+ (Fledge::Runtimes) and unpacked into +work+.
    # Raises Fledge::Error, which says what failed and what is left to do,
    # when it can't be had.
    def self.fetch(computer, runtimes:, work:)
      archive = runtimes.companion(Runtimes.makensis_name(computer), note: NOTE)
      folder = Archive.unpack(archive, into: File.join(work, PROGRAM))
      File.join(folder, Dir.children(folder).fetch(0), PROGRAM)
    rescue Error => e
      raise Error, "#{e.message.rstrip}\nNo app was written, since fledge writes its setup program with makensis. Build again once this " \
        "computer can get it (#{GUIDE}), or have the app get no setup program: write installers in fledge.kdl without nsis."
    end
  end
end
