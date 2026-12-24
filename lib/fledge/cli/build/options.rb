# frozen_string_literal: true

require_relative "../command_line"

module Fledge
  class CLI
    class Build
      # What <tt>fledge build</tt>'s and a phone's +project+'s arguments
      # ask for, as the usage spec reads them: the <tt>--out</tt> folder,
      # the one PATH, and, for a desktop app, the identity <tt>--sign</tt>
      # signs it with, the developer's own command <tt>--sign-command</tt>
      # signs a Windows app with, the keychain profile <tt>--notarize</tt>
      # has Apple notarize a signed macOS app with, and the app
      # <tt>--from</tt> builds from.
      class Options < Data.define(:out, :path, :sign, :from, :sign_command, :notarize, :target)
        # The options that +values+ hold, by the spec's names.
        def self.of(values)
          new(out: values.fetch("out"), path: values.fetch("path"), sign: values["sign"], from: values["from"],
            sign_command: values["sign-command"], notarize: values["notarize"], target: values["target"])
        end

        # Creates the options, with no identity, command, profile, or app
        # that a line didn't give.
        def initialize(out:, path:, sign: nil, from: nil, sign_command: nil, notarize: nil, target: nil)
          super
        end
      end
    end
  end
end
