# frozen_string_literal: true

require_relative "../assembly"
require_relative "../chosen_ruby"
require_relative "../error"
require_relative "../ruby_choice"
require_relative "../runtime_join"

module Fledge
  class BuiltApp
    # The ruby of a built app, which every app built from it keeps: the
    # release it is from, and whether the app's project chose that release.
    class KeptRuby # :nodoc:
      # The comment in an app's fledge.cfg that says which release its project
      # chose, when that isn't the one its Fledge was tested with.
      CHOSEN = /^#{Regexp.escape(Assembly::CHOSEN)}(?<repository>\S+) (?<release>\d+\.\d+\.\d+)\.$/

      # The address of the ruby in an app's notices.
      ADDRESS = %r{https://github\.com/(?<repository>outfit-rb/[\w-]+)/releases/download/v(?<release>\d+\.\d+\.\d+)/ruby-}

      # The Fledge::RubyChoice of the app's project, or +nil+ for an app on
      # the ruby that its Fledge was tested with.
      attr_reader :chosen

      # The ruby of the app that a person gave as +given+, whose runtime is in
      # +contents+ and whose fledge.cfg says +config+.
      def initialize(given, contents:, config:)
        @given = given
        @contents = contents
        @chosen = choice_in(CHOSEN, config)
      end

      # The Fledge::RubyChoice of the release that the ruby is from, chosen or
      # not, or +nil+ for an app that has lost its notices.
      def release
        notices = File.join(@contents, RuntimeJoin::Fitting::TEXT)
        chosen || (choice_in(ADDRESS, File.read(notices, encoding: Encoding::UTF_8)) if File.file?(notices))
      end

      # The name of the folder of its standard library, such as
      # <tt>4.1.0</tt> (RuntimeContents#library).
      def library
        File.basename(Dir.glob("{,ruby/}lib/ruby/gems/*", base: @contents).first.to_s)
      end

      # Raises Fledge::Error when the project whose configuration is +file+
      # chose +choice+, and it is another release.
      def check(choice, file)
        held = release
        return if choice.nil? || choice == held

        raise Error, "--from #{@given} keeps its ruby#{", #{held}," if held} and #{file} chooses #{choice}. " \
          "Take the ruby node out to keep that ruby, or build this project with fledge build."
      end

      # What a build from the app says of its ruby to a project that chose
      # +choice+, or nil: which it is, for a project that chose none, and that
      # Fledge's CI didn't test it.
      def note(choice)
        held = release
        return if held.nil? || (choice && !chosen)

        ["Building on #{@given}'s ruby, #{held}, which the app keeps.", (ChosenRuby::UNTESTED if chosen)].compact.join(" ")
      end

      private def choice_in(pattern, text)
        found = pattern.match(text)
        RubyChoice.new(repository: found[:repository].to_s, release: found[:release].to_s) if found
      end
    end
  end
end
