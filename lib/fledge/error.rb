# frozen_string_literal: true

module Fledge
  # A problem you can fix: a missing app, a computer with no runtime, a runtime
  # that will not download.
  #
  # A build fails for reasons that are yours to fix, and for bugs that
  # are Fledge's. Treating both alike either buries your mistake in a
  # backtrace or hides Fledge's bug behind a polite sentence.
  #
  # Fledge raises this error, with a message written for you, for the
  # first kind only. The command line prints its message and exits with
  # status 1; anything else is a bug and keeps its backtrace.
  #
  # Use it to tell a mistake from a bug when you call Fledge from Ruby.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   begin
  #     Fledge::Platform.find("sparc-solaris")
  #   rescue Fledge::Error => error
  #     warn error.message
  #   end
  #--
  # SPDX-SnippetEnd
  #++
  class Error < StandardError
  end

  # An error about gems of the app: a gem that did not compile, or whose
  # compiled files or Ruby requirement the build refuses.
  #
  # What to do about such a gem can depend on facts the part that found the
  # problem doesn't have, so the error says which gems it is about, for the
  # build to add to the message (Fledge::CarriedVersions).
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   raise Fledge::GemError.new("gem fiddle-1.1.8's extension did not compile", gems: ["fiddle"])
  #--
  # SPDX-SnippetEnd
  #++
  class GemError < Error
    # Each gem the message is about, by its name, or as a message calls it
    # (Fledge::LockedGem#to_s).
    attr_reader :gems

    # Creates the error with +message+, about +gems+.
    def initialize(message, gems:)
      super(message)
      @gems = gems
    end
  end

  # A command line Fledge cannot make sense of: an unrecognized option, a
  # missing value, an unknown platform.
  #
  # A mistake in how +fledge+ was called needs a different answer from
  # a build that failed. The person needs to see how to call it, and a
  # script needs to tell "you called me wrong" from "I tried and failed."
  # GNU tools and the BSDs answer both with exit status 2 and a short
  # usage on standard error.
  #
  # Fledge::CLI catches this error, prints its message, the usage, and
  # <tt>Try 'fledge --help'.</tt>, and exits with status 2. A command
  # raises it from its argument parsing.
  #
  # Use it in a command for any mistake the help text would have
  # prevented.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   raise Fledge::UsageError, "unrecognized option '--frobnicate'"
  #--
  # SPDX-SnippetEnd
  #++
  class UsageError < Error
    # The command whose arguments are wrong, such as <tt>fledge ios
    # project</tt>, or +nil+ for the command Fledge::CLI ran.
    attr_reader :command

    # Creates the error with +message+, about +command+, when a command
    # with commands of its own names one of them.
    def initialize(message = nil, command: nil)
      super(message)
      @command = command
    end
  end
end
