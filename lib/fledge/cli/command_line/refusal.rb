# frozen_string_literal: true

module Fledge
  class CLI
    class CommandLine
      # Why a command line was refused, in words that say what to write.
      # usage-lib says which word it refused and why, and the spec which
      # flags the command takes; its sentences say less than these, such as
      # "unexpected word: y".
      class Refusal
        # What to write in place of each flag that earlier versions of
        # Fledge took, by the flag.
        REMOVED = {
          "-t" => "write --target PLATFORM.",
          "--from" => "run fledge build on the project, with the Fledge in the app that has its gems, as " \
            "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/build-from-an-app.md shows.",
        }.freeze

        # Why a phone's commands lack each of these flags of fledge build's.
        DESKTOP_ONLY = {
          "--target" => "picks a desktop app's platform; a phone's command writes its own phone's project",
          "--sign" => "signs desktop apps; sign a phone's app with Xcode or Gradle",
          "--sign-command" => "signs desktop apps; sign a phone's app with Xcode or Gradle",
          "--notarize" => "notarizes desktop apps; sign a phone's app with Xcode or Gradle",
          "--provisioning-profile" => "is for a Mac app; give a phone's app its profile in Xcode",
        }.freeze

        # Why a flag cannot come with, or without, another, by the flag
        # that the spec says conflicts or requires.
        REASONS = {
          "sign-command" => "--sign and --sign-command each sign the app; give one of them",
          "notarize" => "--notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes",
          "provisioning-profile" => "--provisioning-profile needs --sign IDENTITY, since macOS reads a profile only for a signed app",
        }.freeze

        # The refusal of +words+, whose +tokens+ reach the command
        # +command+, which the words +path+ name.
        def initialize(path:, command:, words:, tokens:)
          @path = path
          @command = command
          @words = words
          @tokens = tokens
        end

        # What is wrong and what to write, or +nil+ when only usage-lib
        # says.
        def message
          value_mistake || unknown_flag || refused_word || missing_command || missing_flag
        end

        # That the flag spelled +switch+ lacks the value of the flag named
        # +name+, such as "-o needs a DIR".
        def needs(switch, name)
          value = value_name(name)
          "#{switch} needs #{value.match?(/\A[AEIO]/) ? 'an' : 'a'} #{value}"
        end

        # A flag without its value. A word that starts with a dash is the
        # next flag, not the value, so a person who meant it as the value is
        # told how to write it.
        private def value_mistake
          switch, word = flag_without_value
          flag = flag_spelled(switch) or return
          return needs(switch, flag) unless word&.start_with?("-")

          "#{needs(switch, flag)}, but the next word, '#{word}', starts with a dash; write a value that starts with a dash as --#{flag}=VALUE"
        end

        # The first flag that takes a value and has none, as the person
        # spelled it, with the word after it: one ending in "=", or one
        # before an empty word, a word that starts with a dash, or
        # nothing. Words from the first that usage-lib refused, and after
        # <tt>--</tt>, are not flags of this command.
        private def flag_without_value
          upto = [@words.index("--") || @words.size, refused_at].min
          @words.take(upto).zip(@words.drop(1)).filter_map { |word, following| lacking_value(word, following) }.first
        end

        # The flag that +word+ spells and the word after it, when the flag
        # lacks its value before +following+; a word ending in "=" lacks it
        # whatever follows.
        private def lacking_value(word, following)
          switch = word.delete_suffix("=")
          return unless flag_spelled(switch)
          return [switch] unless switch == word

          [switch, following] if following.to_s.match?(/\A(-.|\z)/)
        end

        private def unknown_flag
          token = @tokens.find { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::UnknownFlag) } or return

          name, = token.word.split("=")
          return "#{name} is gone: #{REMOVED[name.to_s]}" if REMOVED.key?(name.to_s)
          return "#{name} #{DESKTOP_ONLY[name.to_s]}" if @path.size == 2 && DESKTOP_ONLY.key?(name.to_s)
          return "'#{token.word}' is not a #{subcommands}" unless @path.empty? || @command.subcommands.empty?

          "unrecognized option '#{token.word}'"
        end

        private def refused_word
          token = @tokens.find { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::Refused) } or return

          return "'#{token.word}' is not a #{subcommands}" unless @command.subcommands.empty?

          given = @tokens.select { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::Arg) }.map(&:word)
          "takes one PATH, but got #{[*given, token.word].map { |word| "'#{word}'" }.join(' and ')}"
        end

        # "fledge command", or "fledge ios command: it takes project or run".
        private def subcommands
          return "fledge command" if @path.empty?

          "fledge #{@path.join(' ')} command: it takes #{either(@command.subcommands.keys)}"
        end

        # +names+ as the choices of a sentence: <tt>project or run</tt>, or
        # with more, <tt>project, vendor, or run</tt>.
        private def either(names)
          (names.size > 2) ? "#{names[0...-1].to_a.join(', ')}, or #{names.last}" : names.join(" or ")
        end

        # A command with commands of its own, given none of them.
        private def missing_command
          names = @command.subcommands.keys
          return if names.empty? || @path.empty?

          "needs a command, #{either(names)}, such as fledge #{@path.join(' ')} #{names.first}"
        end

        # A flag the spec says cannot come with, or without, another.
        private def missing_flag
          given = @tokens.flat_map(&:roles).filter_map do |role|
            role.flag if role.is_a?(Ferro::UsageLib::Parse::TokenRole::Flag)
          end
          names = given.map(&:name)
          broken = given.find { |flag| REASONS.key?(flag.name) && broken?(flag, names) }
          REASONS[broken.name] if broken
        end

        private def broken?(flag, names)
          conflicting = flag.conflicts.map { |other| other.delete_prefix("--") } & names
          lacking = flag.requires.map { |other| other.delete_prefix("--") } - names
          !(conflicting + lacking).empty?
        end

        # The index of the first word usage-lib refused, or the number of
        # words when it refused none.
        private def refused_at
          token = @tokens.find do |each|
            role?(each, Ferro::UsageLib::Parse::TokenRole::UnknownFlag) || role?(each, Ferro::UsageLib::Parse::TokenRole::Refused)
          end
          token ? token.index : @words.size
        end

        private def role?(token, kind)
          token.roles.any?(kind)
        end

        # The name of the flag of this command's that +switch+ spells and
        # that takes a value, or +nil+.
        private def flag_spelled(switch)
          found = @command.flags.find do |flag|
            flag.arg && [*flag.long.map { |name| "--#{name}" }, *flag.short.map { |letter| "-#{letter}" }].include?(switch)
          end
          found&.name
        end

        # The name of the value of the flag +name+, such as "DIR".
        private def value_name(name)
          names = @command.flags.filter_map do |flag|
            arg = flag.arg
            arg.name.upcase if arg && flag.name == name
          end
          names.join
        end
      end
    end
  end
end
