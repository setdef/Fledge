# frozen_string_literal: true

require "json"
require_relative "../sbom"
require_relative "bill"
require_relative "laid_out"

module Fledge
  class RuntimeJoin
    # Fits a kit to the ruby it is laid out with (LaidOut). The kit's
    # programs run any ruby of one line as they are. What differs from one
    # ruby to the next is the folder of the standard library, where a file of
    # the kit's goes, and what the kit's notices and bill of materials say of
    # the ruby: its addresses, and Outfit's bill.
    #
    # The ruby a kit was built on is fitted as another is, and its documents
    # come out as Fledge's license audit wrote them, so that every runtime
    # Fledge's CI builds shows whether a kit still says what is looked for
    # here.
    class Fitting # :nodoc:
      # Where a runtime keeps Fledge's notices, and Outfit's.
      TEXT = "notices/NOTICES.txt"
      OUTFIT_TEXT = "#{NOTICES}/NOTICES.txt".freeze

      # A folder of source code that a notice says an app comes with, as a
      # path from the folder that holds +notices+.
      SOURCE = %r{(?<![\w./-])notices/(?:outfit/)?sources/[\w.-]+/}

      # +fit+ is what the kit that was built on the ruby +from+ says fits it,
      # +ruby+ the ruby to fit it to, and +folder+ the one that the runtime
      # keeps a ruby in.
      def initialize(fit, from:, ruby:, folder:)
        @fit = fit
        @from = from
        @ruby = ruby
        @folder = folder
      end

      # Fits the kit in the runtime +laid_out+. Raises Fledge::Error when it
      # doesn't fit.
      def call(laid_out)
        laid_out.move_library(@fit.library)
        laid_out.write(TEXT, readdressed(laid_out))
        laid_out.write(Sbom::PATH, referring(laid_out))
        check_sources(laid_out)
      rescue Misfit => e
        @ruby.refuse(e.message)
      end

      # Fledge's notices, with this ruby's addresses and library.
      private def readdressed(laid_out)
        renamed(laid_out, TEXT).then { |text| replaced(text, "#{@from.base}.", "#{@ruby.base}.", TEXT) }
      end

      # Fledge's bill, referring to the one of this ruby.
      private def referring(laid_out)
        outfit = laid_out.text(Sbom::REFERRED) or raise Misfit, "it has no notices/sbom.spdx.json"
        bill = Bill.new(JSON.parse(renamed(laid_out, Sbom::PATH)), outfit, folder: @folder)
        loads = @fit.loads.transform_values { |path| laid_out.followed(path) }
        Bill.text(bill.refer(loads, from: @from.mark, to: @ruby.mark))
      rescue JSON::ParserError, KeyError, TypeError
        raise Misfit, "its notices/sbom.spdx.json, or that of Fledge's kit, is not a bill that Fledge can read"
      end

      # The kit's document at +path+, with the path of what moved.
      private def renamed(laid_out, path)
        text = laid_out.text(path) or raise Misfit, "Fledge's kit has no #{path}"
        replaced(text, "lib/ruby/#{@fit.library}/", "lib/ruby/#{laid_out.library}/", path)
      end

      private def replaced(text, from, to, path)
        raise Misfit, "#{path} of Fledge's kit doesn't say #{from}" unless text.include?(from)

        text.gsub(from) { to }
      end

      # Whatever source the notices say an app comes with has to be in it.
      private def check_sources(laid_out)
        outfits = laid_out.text(OUTFIT_TEXT).to_s.scan(SOURCE).map { |path| RuntimeJoin.path(path.to_s, folder: @folder) }
        given = (laid_out.text(TEXT).to_s.scan(SOURCE).map(&:to_s) + outfits).uniq
        lacking = given.reject { |source| laid_out.files_in?(source) }
        raise Misfit, "it lacks #{lacking.join(' and ')}, the source that an app's notices say it comes with" unless lacking.empty?
      end
    end
  end
end
