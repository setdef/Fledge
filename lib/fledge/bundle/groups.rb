# frozen_string_literal: true

module Fledge
  class Bundle
    # The groups of a Gemfile as an app has them: those it sets up
    # (+shipped+) and those it leaves out (+left_out+), with the +with+,
    # +without+, and +only+ settings of Bundler's that helped choose them.
    class Groups < Data.define(:shipped, :left_out, :with, :without, :only) # :nodoc:
      # The groups of +definition+ as an app has them, with Bundler's
      # settings read where this is called. An app gets what gem install
      # gives a gem's program, the default group, and what the settings
      # ask for beside it or in its place: of the groups Bundler sets up
      # (Bundler::Definition#requested_groups at Bundler 4.1.1, private
      # there: the Gemfile's groups, less <tt>without</tt> and the
      # optional groups, plus <tt>with</tt>, and only those
      # <tt>only</tt> lists, when it lists any), the default one and
      # those <tt>with</tt> lists, or, under <tt>only</tt>, all of them.
      def self.read(definition)
        settings = Bundler.settings
        with = settings[:with]
        only = settings[:only]
        requested = definition.__send__(:requested_groups).map(&:to_sym)
        shipped = only.empty? ? requested & [:default, *with] : requested
        new(shipped:, left_out: definition.groups - shipped, with:, without: settings[:without], only:)
      end

      # The lines of the app's <tt>.bundle/config</tt> that have its
      # Bundler set up these groups, an empty list too. Bundler takes a
      # setting from the first level that has it, the app's file before
      # the person's <tt>~/.bundle/config</tt>, and an empty string is a
      # value there (Bundler::Settings#[] and #to_array, at Bundler
      # 4.0.20), so a Ruby the app starts with bundler/setup, which reads
      # both files, sets up the app's groups whatever the person's own
      # +without+ or +with+ says. Every group left out is in
      # <tt>without</tt>, the only one of the three settings that can
      # leave out a group neither optional nor listed by the others, and
      # can leave out all of them: an empty <tt>only</tt> limits nothing.
      def settings
        "BUNDLE_WITHOUT: \"#{left_out.join(':')}\"\nBUNDLE_WITH: \"#{with.join(':')}\"\nBUNDLE_ONLY: \"#{only.join(':')}\"\n"
      end

      # What a build says of +lacking+, the groups it left out that hold
      # a gem the app doesn't get, or +nil+ when there are none. No app
      # can have the groups +unshippable+, which would ship Fledge's gem.
      def note(lacking, unshippable: [])
        return if lacking.empty?

        "Leaving out the gem #{(lacking.size == 1) ? 'group' : 'groups'} #{lacking.join(', ')}. #{advice(lacking, unshippable)}"
      end

      # What gets the app the groups of +lacking+, as a command to paste.
      # It leaves out those <tt>without</tt> lists, which Bundler refuses
      # to list in <tt>with</tt> too (Bundler::Settings::Validator).
      private def advice(lacking, unshippable)
        offered = lacking - without - unshippable
        return move(lacking & unshippable) if offered.empty? && (lacking & unshippable).any?
        return "Bundler's without setting lists #{(lacking.size == 1) ? 'it' : 'them'}." if offered.empty?

        "If the app needs #{needed(offered, lacking)}, run #{command(offered)},#{choice(offered)} and build again."
      end

      # What gets the app a gem of +groups+, which would ship Fledge's gem.
      private def move(groups)
        "If the app needs a gem of #{groups.join(' or ')}, move the gem to a group that holds neither " \
          "fledge nor a gem that needs it, since no app can ship fledge."
      end

      private def needed(offered, lacking)
        return offered.join(" or ") unless offered == lacking

        (offered.size == 1) ? "it" : "any of them"
      end

      private def choice(offered)
        " keeping only the ones it needs," if offered.size > 1
      end

      # bundle config set replaces a setting's value, so the command names
      # what the setting has already. Under <tt>only</tt> a group ships
      # once <tt>only</tt> lists it, and an optional one once
      # <tt>with</tt> does too.
      private def command(offered)
        setting, listed = (only.empty? || (offered - only).empty?) ? ["with", with] : ["only", only]
        "fledge bundle config set --local #{setting} #{(listed | offered).join(' ')}"
      end
    end
  end
end
