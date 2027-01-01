# frozen_string_literal: true

require_relative "../readable_name"
require_relative "inside_out"
require_relative "loose_link"

module Fledge
  class MacSigning
    class Seals # :nodoc:
      # What to do about a link.
      REMEDY = "If the app needs what a link leads to, put a copy of it in the link's place. Otherwise leave the link out of the app. " \
        "If a gem has the link, do that in a copy of the gem, which your Gemfile takes with path:."

      # A bundle that codesign refuses, and the links in it that could be why. It
      # is +broken+ when codesign refuses it for something else than a link.
      class Refusal < Data.define(:bundle, :words, :links, :broken) # :nodoc:
        def explained?
          !broken && links.any?
        end
      end

      def initialize(codesign, app)
        @codesign = codesign
        @app = app
      end

      def warnings(programs)
        refusals = ask(programs, "--strict").map { |program, words| refusal(program, words) }
        links = refusals.flat_map(&:links).uniq
        [(about_links(links) if links.any?), *refusals.reject(&:explained?).map { |refusal| about_bundle(refusal) }].compact
      end

      # codesign's strict check alone refuses a link. It stops at the first that
      # leads to nothing, and doesn't say which, so the links are looked for.
      private def refusal(program, words)
        bundle = Place.of(program)&.bundle || program
        broken = ask([program])[program]
        Refusal.new(bundle:, words: broken || words, links: LooseLink.all(bundle), broken: !broken.nil?)
      end

      # codesign gives the path of a file in a bundle only when it is asked for
      # more words.
      private def ask(programs, *strict)
        @codesign.refusals(programs, *strict, "--verbose=1")
      end

      private def about_links(links)
        lines = links.map { |link| "  #{shown(link.path)} leads to #{ReadableName.of(link.target)}" }
        "Apple may refuse to notarize the app, since codesign's strict check refuses a link that leads to nothing, or out of the bundle " \
          "that it is in:\n#{lines.join("\n")}\n#{REMEDY}"
      end

      # The first line is Fledge's, which says that codesign failed.
      private def about_bundle(refusal)
        lines = refusal.words.lines(chomp: true).drop(1).map { |line| "  #{ReadableName.of(line)}" }
        "Apple may refuse to notarize the app, since codesign refuses #{shown(refusal.bundle)}, which it signed:\n#{lines.join("\n")}\n" \
          "If the app doesn't need what codesign refuses, leave it out of the app."
      end

      # A path as it is in the folder that has the app.
      private def shown(path)
        ReadableName.of(path.delete_prefix("#{File.dirname(@app)}/"))
      end
    end
  end
end
