# frozen_string_literal: true

module Fledge
  class Bundle
    # The groups of a Gemfile that the app sets up (+shipped+), with the
    # +with+, +without+, and +only+ settings of Bundler's that chose them.
    class Groups < Data.define(:shipped, :with, :without, :only) # :nodoc:
      # The groups of +definition+ as Bundler's settings, read where
      # this is called, choose among them. The groups Bundler sets up
      # (Bundler::Definition#requested_groups at Bundler 4.1.1: the
      # Gemfile's groups, less <tt>without</tt> and the optional groups,
      # plus <tt>with</tt>, and only those <tt>only</tt> names, when it
      # names any) are private there.
      def self.read(definition)
        settings = Bundler.settings
        new(shipped: definition.__send__(:requested_groups).map(&:to_sym), with: settings[:with], without: settings[:without],
          only: settings[:only])
      end

      # The lines of the app's <tt>.bundle/config</tt> that have its
      # Bundler set up these groups, an empty list too. Bundler takes a
      # setting from the first level that has it, the app's file before
      # the person's <tt>~/.bundle/config</tt>, and an empty string is a
      # value there (Bundler::Settings#[] and #to_array, at Bundler
      # 4.0.20), so a Ruby the app starts with bundler/setup, which reads
      # both files, sets up the app's groups whatever the person's own
      # +without+ or +with+ says.
      def settings
        "BUNDLE_WITHOUT: \"#{without.join(':')}\"\nBUNDLE_WITH: \"#{with.join(':')}\"\nBUNDLE_ONLY: \"#{only.join(':')}\"\n"
      end
    end
  end
end
