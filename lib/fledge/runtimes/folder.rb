# frozen_string_literal: true

require "digest"
require_relative "../error"
require_relative "../version"

module Fledge
  class Runtimes
    # FLEDGE_RUNTIME_DIR, as a source of the two parts of a runtime, each
    # under the name its release gives it. The kit must be the one the
    # release's SHA256SUMS lists, unless +unchecked+; Outfit's archive must
    # always be the one the kit was tested with. Nothing else in the folder
    # is read.
    class Folder # :nodoc:
      def initialize(directory, unchecked:, release:, log:)
        @directory = File.expand_path(directory)
        @given = directory
        @unchecked = unchecked
        @release = release
        @log = log
        @checked = {} # : Hash[String, String]
      end

      # The kit +name+, checked once. +runtime+ is the name of the archive
      # that an earlier Fledge took from this folder, which says to a person
      # who has only that one what to put here.
      def kit(name, runtime)
        path = File.join(@directory, name)
        raise Error, missing(name, runtime) unless File.file?(path)

        @checked[name] ||= checked(name, path) { @release.kit_sums }
      end

      # The kit +name+ when the folder has it, and this computer can check
      # it without the network, or +nil+.
      def kit_at_hand(name)
        path = File.join(@directory, name)
        return nil unless File.file?(path)

        @checked[name] ||= checked(name, path) { @release.kept_sums }
      end

      # The file +name+ of Fledge's release, which +note+ describes, checked
      # once, as a kit is.
      def companion(name, note:)
        path = File.join(@directory, name)
        unless File.file?(path)
          raise Error, "#{about} which has no #{name}: copy it there from Fledge's v#{VERSION} release (#{RELEASES_PAGE}/tag/v#{VERSION}). It is #{note}."
        end

        @checked[name] ||= checked(name, path) { @release.kit_sums }
      end

      # The archive of Outfit's that +kit+ was tested with.
      def outfit(kit)
        path = File.join(@directory, kit.name)
        needed = "the archive of Outfit's ruby that #{File.basename(kit.path)} was tested with, in Outfit's release #{kit.release} " \
          "(#{kit.url}). Two versions of Fledge can need different files of that name, so each needs a folder of its own."
        raise Error, "#{about} which has no #{kit.name}: copy #{needed}" unless File.file?(path)

        actual = Digest::SHA256.file(path).hexdigest
        return path if actual == kit.sha256

        raise Error, "#{about} whose #{kit.name} has SHA-256 #{actual}, not #{kit.sha256}. Copy #{needed}"
      end

      # #outfit when the folder has a file of its name, or +nil+.
      def outfit_at_hand(kit)
        outfit(kit) if File.file?(File.join(@directory, kit.name))
      end

      # The archive of Outfit's that is +ruby+ (a Fledge::RuntimeJoin::Ruby),
      # in the subfolder +folder+, since each of Outfit's releases gives its
      # archives the same names.
      def chosen(ruby, folder)
        pinned("#{folder}/#{ruby.name}", ruby.url, ruby.sha256)
      end

      # #chosen when the folder has a file of its name, or +nil+.
      def chosen_at_hand(ruby, folder)
        chosen(ruby, folder) if File.file?(File.join(@directory, folder, ruby.name))
      end

      # The program at +url+, which +note+ describes, under its name there.
      def tool(url, sha256:, note:)
        pinned(File.basename(url), url, sha256, " It is #{note}.")
      end

      # The file +name+, a copy of the one at +url+. Like the archive a kit
      # was tested with, it must always have the SHA-256 it is pinned to.
      private def pinned(name, url, sha256, note = "")
        path = File.join(@directory, name)
        raise Error, "#{about} which has no #{name}: copy it there from #{url}.#{note}" unless File.file?(path)

        actual = Digest::SHA256.file(path).hexdigest
        return path if actual == sha256

        raise Error, "#{about} whose #{name} has SHA-256 #{actual}, not #{sha256}. Copy it again from #{url}."
      end

      # The paths of +files+, each a Hash of what #tool takes.
      def tools(files)
        problems = [] # : Array[String]
        paths = files.filter_map do |file|
          tool(file.fetch(:url), sha256: file.fetch(:sha256), note: file.fetch(:note))
        rescue Error => e
          problems << e.message
          nil
        end
        raise Error, problems.join("\n") unless problems.empty?

        paths
      end

      private def about
        "FLEDGE_RUNTIME_DIR is #{@given},"
      end

      private def missing(name, runtime)
        message = "#{about} which has no #{name}"
        return message unless File.file?(File.join(@directory, runtime))

        "#{message}. It has #{runtime}, which this Fledge doesn't read: it takes a runtime in two files, #{name} from Fledge's release " \
          "and the archive of Outfit's ruby that the kit names. Put both there."
      end

      # +path+, when FLEDGE_RUNTIME_DIR_UNCHECKED is set, as the log then
      # says, or when it matches what the release lists for +name+, as the
      # block answers it. Any other kit fails the build.
      private def checked(name, path)
        if @unchecked
          @log&.puts "#{name} in FLEDGE_RUNTIME_DIR (#{@given}) is used unchecked, since FLEDGE_RUNTIME_DIR_UNCHECKED is set"
          return path
        end
        sums = yield
        unless sums
          raise Error, "#{about} and #{name} can't be checked without the v#{VERSION} release's #{SUMS}, " \
            "which fledge build --from doesn't download. Build once without --from, or set FLEDGE_RUNTIME_DIR_UNCHECKED=1 " \
            "to use it unchecked."
        end
        actual = Digest::SHA256.file(path).hexdigest
        return path if actual == sums[name]

        raise Error, "#{about} whose #{name} has SHA-256 #{actual}, but the v#{VERSION} release's " \
          "#{SUMS} lists #{sums[name] || 'nothing'} for it. Copy it again from the v#{VERSION} release, or, if you built it " \
          "yourself (rake runtime), set FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked."
      end
    end
  end
end
