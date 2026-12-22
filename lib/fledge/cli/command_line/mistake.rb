# frozen_string_literal: true

require_relative "../../error"

module Fledge
  class CLI
    class CommandLine
      # Why a command line was refused, in words that say what to write.
      # usage-lib says which word it refused and why, and the spec which
      # flags the command takes; its sentences say less than these, such as
      # "unexpected word: y".
      class Mistake < UsageError
        # Flags that earlier versions of Fledge took.
        REMOVED = %w[-t --target].freeze

        # Why a phone's commands lack each of these flags of fledge build's.
        DESKTOP_ONLY = {
          "--sign" => "signs desktop apps; sign a phone's app with Xcode or Gradle",
          "--sign-command" => "signs desktop apps; sign a phone's app with Xcode or Gradle",
          "--notarize" => "notarizes desktop apps; sign a phone's app with Xcode or Gradle",
          "--from" => "builds this computer's app from one fledge built; a phone's project is written from its project alone",
        }.freeze

        # Why a flag cannot come with, or without, another, by the flag
        # that the spec says conflicts or requires.
        REASONS = {
          "sign-command" => "--sign and --sign-command each sign the app; give one of them",
          "notarize" => "--notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes",
        }.freeze

        # The mistake that +failure+, usage-lib's error, found in +words+,
        # whose +tokens+ reach the command +command+, which the words
        # +path+ name.
        def initialize(path:, command:, words:, tokens:, failure:)
          @path = path
          @spec_command = command
          @words = words
          @tokens = tokens
          @failure = failure
          super(explanation, command: ["fledge", *path].join(" "))
        end

        # The mistake of the flag named +name+ without its value.
        def without_value(name)
          flag = @spec_command.flags.find { |each| each.name == name } or return self

          UsageError.new(needs("--#{name}", flag), command:)
        end

        private def explanation
          dash_value || missing_value || unknown_flag || refused_word || missing_command || missing_flag ||
            @failure&.message.to_s.lines.first.to_s.chomp
        end

        # A flag whose value is the next word, which starts with a dash and
        # so is the next flag.
        private def dash_value
          limit = [@words.index("--") || @words.size, refused_at].min
          index = (1...limit).find { |i| value_flag(@words[i]) && @words[i + 1]&.match?(/\A-./) && refused_at >= i + 1 }
          return unless index

          switch = @words.fetch(index)
          flag = value_flag(switch) or return
          "#{needs(switch, flag)}, but the next word, '#{@words[index + 1]}', starts with a dash; " \
            "write a value that starts with a dash as --#{flag.name}=VALUE"
        end

        private def missing_value
          switch = @words.last.to_s
          flag = value_flag(switch)
          needs(switch, flag) if flag && @words.index("--").nil? && @words.size > 1 && @failure && refused_at == @words.size
        end

        private def unknown_flag
          token = @tokens.find { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::UnknownFlag) } or return

          name = token.word[/\A[^=]+/].to_s
          return "#{name} is gone: a build is for this computer. Build each platform's app on that platform." if REMOVED.include?(name)
          return "#{name} #{DESKTOP_ONLY[name]}" if DESKTOP_ONLY.key?(name) && !@path.empty? && @path.first != "build" && @path.size > 1
          return "'#{token.word}' is not a #{subcommands}" if @path.size == 1 && !@spec_command.subcommands.empty?

          "unrecognized option '#{token.word}'"
        end

        private def refused_word
          token = @tokens.find { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::Refused) } or return

          return "'#{token.word}' is not a #{subcommands}" unless @spec_command.subcommands.empty?

          given = @tokens.select { |each| role?(each, Ferro::UsageLib::Parse::TokenRole::Arg) }.map(&:word)
          "takes one PATH, but got #{[*given, token.word].map { |word| "'#{word}'" }.join(' and ')}"
        end

        # "fledge command", or "fledge ios command: it takes project or run".
        private def subcommands
          return "fledge command" if @path.empty?

          "fledge #{@path.join(' ')} command: it takes #{@spec_command.subcommands.keys.join(' or ')}"
        end

        private def missing_command
          return unless @failure.is_a?(Ferro::UsageLib::Error::UsageErr::MissingSubcommand)

          names = @spec_command.subcommands.keys
          "needs a command, #{names.join(' or ')}, such as fledge #{@path.join(' ')} #{names.first}"
        end

        # A flag the spec says cannot come with, or without, another.
        private def missing_flag
          given = @tokens.flat_map(&:roles).filter_map do |role|
            role.flag.name if role.is_a?(Ferro::UsageLib::Parse::TokenRole::Flag)
          end
          given.filter_map { |name| REASONS[name] if broken?(name, given) }.first
        end

        private def broken?(name, given)
          flag = @spec_command.flags.find { |each| each.name == name } or return false

          flag.conflicts.any? { |other| given.include?(other.delete_prefix("--")) } ||
            flag.requires.any? { |other| !given.include?(other.delete_prefix("--")) }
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

        # The flag of this command's that +switch+ spells and that takes a
        # value, or +nil+.
        private def value_flag(switch)
          @spec_command.flags.find do |flag|
            flag.arg && [*flag.long.map { |name| "--#{name}" }, *flag.short.map { |letter| "-#{letter}" }].include?(switch)
          end
        end

        # "-o needs a DIR".
        private def needs(switch, flag)
          name = flag.arg&.name.to_s.upcase
          "#{switch} needs #{name.match?(/\A[AEIO]/) ? 'an' : 'a'} #{name}"
        end
      end
    end
  end
end
