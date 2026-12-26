# frozen_string_literal: true

require_relative "../error"

module Fledge
  class RuntimeJoin
    # An archive of Outfit's ruby that a kit is joined with: the +url+ it is
    # published at and the +sha256+ it must have. +pinned_by+ is what says
    # so, as words that the URL follows, and +advice+ what a person can do
    # when no runtime can be made of it.
    class Ruby < Data.define(:url, :sha256, :pinned_by, :advice) # :nodoc:
      # The name Outfit publishes the archive under.
      def name
        File.basename(url)
      end

      # The release of Outfit's that publishes it, or +nil+ for a URL that is
      # no release's.
      def release
        url[%r{/releases/download/([^/]+)/}, 1]
      end

      # The address of each file that the release publishes of this ruby,
      # less its extension.
      def base
        url.delete_suffix(Archive::TAR_GZ)
      end

      # What ends the SPDX namespace of the bill of a runtime on this ruby,
      # so that no two runtimes' bills have one.
      def mark
        sha256[0, 16].to_s
      end

      # Raises Fledge::Error, saying why no runtime can be made of this ruby,
      # +fault+, and what to do about it.
      def refuse(fault)
        raise Error, "#{name}, from Outfit's release #{release}, can't be used: #{fault}. #{advice}"
      end
    end
  end
end
