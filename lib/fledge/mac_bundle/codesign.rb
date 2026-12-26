# frozen_string_literal: true

require_relative "../command"

module Fledge
  class MacBundle
    # The ad hoc signature a Mac gives a bundle, with Apple's codesign.
    module Codesign # :nodoc:
      # Signs +bundle+, a Fledge::MacBundle, which seals its files.
      def self.call(bundle)
        Command.run("codesign", "--force", "--sign", "-", "--identifier", bundle.identifier, bundle.path, install: MacBundle::INSTALL)
      end
    end
  end
end
